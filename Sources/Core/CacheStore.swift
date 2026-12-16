import Foundation
import SQLite3

/// A small on-disk cache for what the app reads most: a forum's thread list and a thread's floors.
///
/// The Android app keeps the same two things in Room. Here the store is plain SQLite, opened once,
/// and every entry carries the time it was written so a stale page can be shown while a fresh one
/// loads, then replaced.
final class CacheStore {
    static let shared = CacheStore()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "oolong.cache")
    /// A page older than this is only shown behind a refresh, never as the answer.
    static let staleAfter: TimeInterval = 60 * 60 * 6

    private init() {
        open()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func open() {
        let manager = FileManager.default
        guard let folder = manager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let path = folder.appendingPathComponent("oolong.sqlite").path

        guard sqlite3_open(path, &db) == SQLITE_OK else {
            db = nil
            return
        }
        execute("PRAGMA journal_mode=WAL;")
        execute("""
            CREATE TABLE IF NOT EXISTS page (
                key TEXT PRIMARY KEY,
                body BLOB NOT NULL,
                written REAL NOT NULL
            );
            """)
    }

    private func execute(_ sql: String) {
        guard let db else { return }
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK {
            sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
    }

    // MARK: - Pages

    /// Stores one page of data under a key.
    func store(_ data: Data, for key: String) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            var statement: OpaquePointer?
            let sql = "INSERT OR REPLACE INTO page (key, body, written) VALUES (?, ?, ?);"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_text(statement, 1, key, -1, Self.transient)
            data.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                sqlite3_bind_blob(statement, 2, base, Int32(data.count), Self.transient)
            }
            sqlite3_bind_double(statement, 3, Date().timeIntervalSince1970)
            sqlite3_step(statement)
            // The cache had no ceiling: every page ever read stayed on disk. Keep the newest
            // 300 pages and drop anything older than a week — older than that is stale anyway.
            self.execute("DELETE FROM page WHERE key NOT IN (SELECT key FROM page ORDER BY written DESC LIMIT 300);")
            self.execute("DELETE FROM page WHERE written < \(Date().timeIntervalSince1970 - 7 * 24 * 3600);")
        }
    }

    /// Reads a page back, with the age it was written at, or nothing when it isn't there.
    /// The read runs on the same serial queue as the writes: reading the database
    /// directly raced a store/remove in flight and could hand back the page that
    /// was just replaced or deleted.
    func load(_ key: String) -> (data: Data, age: TimeInterval)? {
        queue.sync { loadLocked(key) }
    }

    private func loadLocked(_ key: String) -> (data: Data, age: TimeInterval)? {
        guard let db else { return nil }
        var statement: OpaquePointer?
        let sql = "SELECT body, written FROM page WHERE key = ? LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_text(statement, 1, key, -1, Self.transient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }

        let length = sqlite3_column_bytes(statement, 0)
        guard length > 0, let blob = sqlite3_column_blob(statement, 0) else { return nil }
        let data = Data(bytes: blob, count: Int(length))
        let written = sqlite3_column_double(statement, 1)
        return (data, Date().timeIntervalSince1970 - written)
    }

    /// Reads a page only when it is still fresh enough to show as the answer.
    func loadFresh(_ key: String) -> Data? {
        guard let entry = load(key), entry.age < Self.staleAfter else { return nil }
        return entry.data
    }

    func remove(_ key: String) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM page WHERE key = ?;", -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, key, -1, Self.transient)
            sqlite3_step(statement)
        }
    }

    /// Empties the cache; the settings page calls this beside clearing images.
    func removeAll() {
        queue.async { [weak self] in
            self?.execute("DELETE FROM page;")
        }
    }

    func size() -> Int64 {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let folder else { return 0 }
        var total: Int64 = 0
        for suffix in ["oolong.sqlite", "oolong.sqlite-wal", "oolong.sqlite-shm"] {
            let path = folder.appendingPathComponent(suffix).path
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let bytes = attributes[.size] as? Int64 {
                total += bytes
            }
        }
        return total
    }

    /// The destructor SQLite keeps a copy with; the closure keeps it alive for the bind call.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}

/// The keys the cache uses, so the same page always lands under the same name.
///
/// The tab and the account are part of the key: 精华 and 热门 ask with the same
/// sort (-1) and differ only in tab id/type, so without the tab the second tab
/// read the first tab's cached pages; and a page carries this account's like
/// and follow marks, so without the account a switch read the previous
/// account's marks. Keys written by older builds simply never match again.
enum CacheKey {
    static func threads(forum: String, page: Int, sort: Int, onlyAuthor: Bool,
                        tabId: Int = 0, tabType: Int = 0, account: String) -> String {
        "threads|\(account)|\(forum)|\(page)|\(sort)|\(onlyAuthor ? 1 : 0)|\(tabId)|\(tabType)"
    }

    static func posts(thread: Int64, page: Int, sort: Int, onlyAuthor: Bool,
                      account: String) -> String {
        "posts|\(account)|\(thread)|\(page)|\(sort)|\(onlyAuthor ? 1 : 0)"
    }

    /// The account part of a key: the uid when there is one, "anon" signed
    /// out, and a one-way hash of the credential when the uid is missing —
    /// the credential itself never lands in the cache database.
    static func accountTag(uid: String, bduss: String?) -> String {
        if !uid.isEmpty { return uid }
        guard let bduss, !bduss.isEmpty else { return "anon" }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bduss.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return "h\(String(hash, radix: 16))"
    }
}
