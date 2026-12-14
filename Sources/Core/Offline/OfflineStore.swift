import Foundation
import SQLite3

/// How far a saved thread got.
enum OfflineState: Int {
    /// A save is running.
    case saving = 0
    /// Saved whole.
    case saved = 1
    /// The save failed partway; what was saved stays readable.
    case failed = 2
    /// The thread is gone on the server; what was saved stays readable.
    case gone = 3

    var label: String {
        switch self {
        case .saving: return "保存中"
        case .saved: return "已保存"
        case .failed: return "保存失败"
        case .gone: return "原帖已删"
        }
    }
}

/// One thread saved for offline reading, the way upstream's Room table keeps it.
struct OfflineRecord: Identifiable, Hashable {
    let threadId: Int64
    let title: String
    let forumId: Int64
    let forumName: String
    let authorName: String
    let onlyAuthor: Bool
    let pages: Int
    let totalPages: Int
    let posts: Int
    let pictures: Int
    let missingPictures: Int
    let bytes: Int64
    let savedAt: Date
    let updatedAt: Date
    let state: OfflineState

    var id: Int64 { threadId }
}

/// Where saved threads live, mirroring upstream's Room table plus its filesDir
/// layout — and deliberately NOT the cache: the store lives under Application
/// Support, so clearing the cache never deletes a saved thread.
final class OfflineStore {
    static let shared = OfflineStore()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "oolong.offline")

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init() {
        open()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func open() {
        let manager = FileManager.default
        guard let folder = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let base = folder.appendingPathComponent("offline", isDirectory: true)
        try? manager.createDirectory(at: base, withIntermediateDirectories: true)
        // Saved threads and their pictures are a reading list for this device, not something
        // to carry into a backup of another one: the folder holds other people's post text and
        // is readable after the account is gone.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = base
        try? excluded.setResourceValues(values)
        let path = base.appendingPathComponent("offline.sqlite").path

        guard sqlite3_open(path, &db) == SQLITE_OK else {
            db = nil
            return
        }
        execute("PRAGMA journal_mode=WAL;")
        // One statement per execute: prepare only reads the first statement,
        // so two CREATEs in one string would silently drop the second.
        execute("""
            CREATE TABLE IF NOT EXISTS offline_threads (
                thread_id INTEGER PRIMARY KEY,
                title TEXT NOT NULL,
                forum_id INTEGER NOT NULL,
                forum_name TEXT NOT NULL,
                author_name TEXT NOT NULL,
                only_author INTEGER NOT NULL,
                pages INTEGER NOT NULL,
                total_pages INTEGER NOT NULL,
                posts INTEGER NOT NULL,
                pictures INTEGER NOT NULL,
                missing_pictures INTEGER NOT NULL,
                bytes INTEGER NOT NULL,
                saved_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                state INTEGER NOT NULL
            );
            """)
        execute("""
            CREATE TABLE IF NOT EXISTS offline_pictures (
                name TEXT PRIMARY KEY,
                thread_id INTEGER NOT NULL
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

    // MARK: - Folders and files

    /// The folder that holds one thread's pages and pictures.
    static func threadFolder(threadId: Int64) -> URL? {
        let manager = FileManager.default
        guard let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("offline/\(threadId)", isDirectory: true)
    }

    /// One saved page of a thread, as the server sent it.
    static func pageFile(threadId: Int64, page: Int) -> URL? {
        threadFolder(threadId: threadId)?.appendingPathComponent("pages/\(String(format: "%04d", page)).bin")
    }

    /// The file name for a picture, from its URL: a stable hash keeps the name
    /// short and unique, and the extension stays so the type reads off the name.
    static func pictureName(for url: URL) -> String {
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in url.absoluteString.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "%016llx.%@", hash, ext)
    }

    /// The file for a picture of one thread, or nil when the folder is unknown.
    static func pictureFile(threadId: Int64, name: String) -> URL? {
        threadFolder(threadId: threadId)?.appendingPathComponent("pictures/\(name)")
    }

    /// The saved file for a picture URL, from any thread that saved it — how the
    /// image loader finds an offline picture without knowing which thread it
    /// came from. Nil when no saved thread holds it, or the file is gone.
    func localImageURL(for url: URL) -> URL? {
        let name = Self.pictureName(for: url)
        var threadId: Int64?
        queue.sync {
            guard let db else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT thread_id FROM offline_pictures WHERE name = ?;", -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, name, -1, Self.transient)
            if sqlite3_step(statement) == SQLITE_ROW {
                threadId = sqlite3_column_int64(statement, 0)
            }
        }
        guard let threadId, let file = Self.pictureFile(threadId: threadId, name: name) else { return nil }
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Deletes a thread's pages and pictures from disk. The record itself is
    /// removed separately, so a failed delete cannot strand a record that
    /// points at nothing.
    func deleteThreadFiles(threadId: Int64) {
        guard let folder = Self.threadFolder(threadId: threadId) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Records

    func record(for threadId: Int64) -> OfflineRecord? {
        var found: OfflineRecord?
        queue.sync {
            guard let db else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT * FROM offline_threads WHERE thread_id = ?;", -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, threadId)
            if sqlite3_step(statement) == SQLITE_ROW {
                found = Self.record(from: statement)
            }
        }
        return found
    }

    /// All saved threads, newest saved first.
    func allRecords() -> [OfflineRecord] {
        var records: [OfflineRecord] = []
        queue.sync {
            guard let db else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT * FROM offline_threads ORDER BY saved_at DESC;", -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            while sqlite3_step(statement) == SQLITE_ROW {
                if let record = Self.record(from: statement) { records.append(record) }
            }
        }
        return records
    }

    func upsert(_ record: OfflineRecord) {
        queue.sync {
            guard let db else { return }
            var statement: OpaquePointer?
            let sql = """
                INSERT OR REPLACE INTO offline_threads
                (thread_id, title, forum_id, forum_name, author_name, only_author,
                 pages, total_pages, posts, pictures, missing_pictures, bytes,
                 saved_at, updated_at, state)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, record.threadId)
            sqlite3_bind_text(statement, 2, record.title, -1, Self.transient)
            sqlite3_bind_int64(statement, 3, record.forumId)
            sqlite3_bind_text(statement, 4, record.forumName, -1, Self.transient)
            sqlite3_bind_text(statement, 5, record.authorName, -1, Self.transient)
            sqlite3_bind_int(statement, 6, record.onlyAuthor ? 1 : 0)
            sqlite3_bind_int(statement, 7, Int32(record.pages))
            sqlite3_bind_int(statement, 8, Int32(record.totalPages))
            sqlite3_bind_int(statement, 9, Int32(record.posts))
            sqlite3_bind_int(statement, 10, Int32(record.pictures))
            sqlite3_bind_int(statement, 11, Int32(record.missingPictures))
            sqlite3_bind_int64(statement, 12, record.bytes)
            sqlite3_bind_double(statement, 13, record.savedAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 14, record.updatedAt.timeIntervalSince1970)
            sqlite3_bind_int(statement, 15, Int32(record.state.rawValue))
            sqlite3_step(statement)
        }
    }

    /// Removes the record and its picture index rows. The files go with
    /// deleteThreadFiles, called by the same delete.
    func deleteRecord(threadId: Int64) {
        queue.sync {
            guard let db else { return }
            execute("DELETE FROM offline_threads WHERE thread_id = \(threadId);")
            execute("DELETE FROM offline_pictures WHERE thread_id = \(threadId);")
        }
    }

    /// How much every saved thread holds, for the storage page.
    func totalBytes() -> Int64 {
        var total: Int64 = 0
        queue.sync {
            guard let db else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(bytes), 0) FROM offline_threads;", -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            if sqlite3_step(statement) == SQLITE_ROW {
                total = sqlite3_column_int64(statement, 0)
            }
        }
        return total
    }

    /// Notes that a thread saved a picture under this name, so the image loader
    /// can find it again.
    func registerPicture(name: String, threadId: Int64) {
        queue.sync {
            guard let db else { return }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO offline_pictures (name, thread_id) VALUES (?, ?);", -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, name, -1, Self.transient)
            sqlite3_bind_int64(statement, 2, threadId)
            sqlite3_step(statement)
        }
    }

    private static func record(from statement: OpaquePointer?) -> OfflineRecord? {
        guard let statement else { return nil }
        func text(_ index: Int32) -> String {
            guard let pointer = sqlite3_column_text(statement, index) else { return "" }
            return String(cString: pointer)
        }
        return OfflineRecord(
            threadId: sqlite3_column_int64(statement, 0),
            title: text(1),
            forumId: sqlite3_column_int64(statement, 2),
            forumName: text(3),
            authorName: text(4),
            onlyAuthor: sqlite3_column_int(statement, 5) != 0,
            pages: Int(sqlite3_column_int(statement, 6)),
            totalPages: Int(sqlite3_column_int(statement, 7)),
            posts: Int(sqlite3_column_int(statement, 8)),
            pictures: Int(sqlite3_column_int(statement, 9)),
            missingPictures: Int(sqlite3_column_int(statement, 10)),
            bytes: sqlite3_column_int64(statement, 11),
            savedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 12)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 13)),
            state: OfflineState(rawValue: Int(sqlite3_column_int(statement, 14))) ?? .failed
        )
    }
}
