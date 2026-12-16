import Foundation

/// The signed-in account, as the app keeps it. BDUSS is the credential every request carries.
struct Session: Codable, Equatable, Identifiable {
    var bduss: String
    var stoken: String?
    var zid: String?
    var uid: String
    var userName: String
    var portrait: String
    var tbs: String?
    /// The cookie header the passport page left, kept to re-attach the web session.
    var cookie: String?
    var baiduId: String?

    var id: String { uid.isEmpty ? bduss.prefix(12).description : uid }
    var uidValue: Int64 { Int64(uid) ?? 0 }
    var displayName: String { userName.isEmpty ? "贴吧用户" : userName.bidiIsolated }
    var portraitURL: URL? { TiebaUser.portraitURL(portrait) }
}

/// Keeps every signed-in account and which one is in use, as data/account does on Android.
///
/// The archive lives in the Keychain (see KeychainStore): BDUSS is the credential every
/// request carries, so a UserDefaults copy would ride a device backup in plain text.
/// Accounts saved by a build that still used UserDefaults are read once on launch and
/// moved over, then the clear-text copy is deleted.
final class SessionStore {
    static let shared = SessionStore()

    /// One Keychain item holds the accounts and the current one together, so a write is
    /// a single item and the two can never disagree.
    private struct Archive: Codable {
        var accounts: [Session]
        var currentId: String?
    }

    private let keychainAccount = "accounts"
    /// Where the archive lived before the move to the Keychain.
    private let legacyListKey = "session.accounts"
    private let legacyCurrentKey = "session.currentUid"
    /// Both are injectable so a test can use its own Keychain service and defaults suite
    /// instead of the app's live account.
    private let service: String
    private let defaults: UserDefaults

    /// Guards every read and write below. updateTbs arrives on the network path
    /// (TiebaErrorReader, off the main thread) while switching and removing accounts
    /// happen on the main thread, so unsynchronised access would race on the array
    /// and on the Keychain write. Recursive because updateTbs goes through save.
    private let lock = NSRecursiveLock()
    private var storedAccounts: [Session] = []
    private var storedSession: Session?
    /// Whether the last change reached the Keychain, for callers (login)
    /// that do not get the persist result handed back directly.
    private var storedPersistSucceeded = true

    var lastPersistSucceeded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedPersistSucceeded
    }

    var accounts: [Session] {
        lock.lock()
        defer { lock.unlock() }
        return storedAccounts
    }

    var session: Session? {
        lock.lock()
        defer { lock.unlock() }
        return storedSession
    }

    init(service: String = KeychainStore.defaultService, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        load()
    }

    private func load() {
        lock.lock()
        defer { lock.unlock() }
        if let data = KeychainStore.data(account: keychainAccount, service: service),
           let archive = try? JSONDecoder().decode(Archive.self, from: data) {
            storedAccounts = archive.accounts
            storedSession = storedAccounts.first { $0.id == archive.currentId } ?? storedAccounts.first
            return
        }
        // No Keychain item yet: take the old UserDefaults copy, if there is one, and move it.
        guard let data = defaults.data(forKey: legacyListKey),
              let decoded = try? JSONDecoder().decode([Session].self, from: data) else { return }
        storedAccounts = decoded
        let current = defaults.string(forKey: legacyCurrentKey)
        storedSession = storedAccounts.first { $0.id == current } ?? storedAccounts.first
        // Drop the clear-text copy only once the Keychain holds it: a Keychain failure
        // must not lose the account.
        if persist() {
            defaults.removeObject(forKey: legacyListKey)
            defaults.removeObject(forKey: legacyCurrentKey)
        }
    }

    /// Call with the lock held. A failed write is recorded, never silent:
    /// the in-memory state has already changed, so without a trace a sign-out
    /// or switch that never reached the Keychain looks done until the next
    /// launch brings the old account back (re-signing with another
    /// certificate is exactly when Keychain writes start failing).
    @discardableResult
    private func persist() -> Bool {
        let archive = Archive(accounts: storedAccounts, currentId: storedSession?.id)
        guard let data = try? JSONEncoder().encode(archive),
              KeychainStore.set(data, account: keychainAccount, service: service) else {
            // Record the transition only: updateTbs persists on the network
            // path, and a broken Keychain would otherwise fill the log.
            if storedPersistSucceeded {
                DiagnosticsStore.shared.record(.session, message: "账号保存失败",
                                               detail: "Keychain 写入失败，重启后可能恢复为上次保存的账号状态")
            }
            storedPersistSucceeded = false
            return false
        }
        storedPersistSucceeded = true
        return true
    }

    /// Whether the change reached the Keychain; false means it holds for
    /// this launch only and the caller should say so.
    @discardableResult
    func save(_ session: Session) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let index = storedAccounts.firstIndex(where: { $0.id == session.id }) {
            storedAccounts[index] = session
        } else {
            storedAccounts.append(session)
        }
        storedSession = session
        return persist()
    }

    @discardableResult
    func switchTo(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let found = storedAccounts.first(where: { $0.id == id }) else { return false }
        storedSession = found
        return persist()
    }

    func updateTbs(_ tbs: String) {
        lock.lock()
        defer { lock.unlock() }
        guard var current = storedSession, !tbs.isEmpty else { return }
        current.tbs = tbs
        save(current)
    }

    @discardableResult
    func remove(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storedAccounts.removeAll { $0.id == id }
        if storedSession?.id == id {
            storedSession = storedAccounts.first
        }
        return persist()
    }

    @discardableResult
    func clear() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storedAccounts = []
        storedSession = nil
        return persist()
    }
}
