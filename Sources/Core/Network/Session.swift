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

    private(set) var accounts: [Session] = []
    private(set) var session: Session?

    init(service: String = KeychainStore.defaultService, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        load()
    }

    private func load() {
        if let data = KeychainStore.data(account: keychainAccount, service: service),
           let archive = try? JSONDecoder().decode(Archive.self, from: data) {
            accounts = archive.accounts
            session = accounts.first { $0.id == archive.currentId } ?? accounts.first
            return
        }
        // No Keychain item yet: take the old UserDefaults copy, if there is one, and move it.
        guard let data = defaults.data(forKey: legacyListKey),
              let decoded = try? JSONDecoder().decode([Session].self, from: data) else { return }
        accounts = decoded
        let current = defaults.string(forKey: legacyCurrentKey)
        session = accounts.first { $0.id == current } ?? accounts.first
        // Drop the clear-text copy only once the Keychain holds it: a Keychain failure
        // must not lose the account.
        if persist() {
            defaults.removeObject(forKey: legacyListKey)
            defaults.removeObject(forKey: legacyCurrentKey)
        }
    }

    @discardableResult
    private func persist() -> Bool {
        let archive = Archive(accounts: accounts, currentId: session?.id)
        guard let data = try? JSONEncoder().encode(archive) else { return false }
        return KeychainStore.set(data, account: keychainAccount, service: service)
    }

    func save(_ session: Session) {
        if let index = accounts.firstIndex(where: { $0.id == session.id }) {
            accounts[index] = session
        } else {
            accounts.append(session)
        }
        self.session = session
        persist()
    }

    func switchTo(_ id: String) {
        guard let found = accounts.first(where: { $0.id == id }) else { return }
        session = found
        persist()
    }

    func updateTbs(_ tbs: String) {
        guard var current = session, !tbs.isEmpty else { return }
        current.tbs = tbs
        save(current)
    }

    func remove(_ id: String) {
        accounts.removeAll { $0.id == id }
        if session?.id == id {
            session = accounts.first
        }
        persist()
    }

    func clear() {
        accounts = []
        session = nil
        persist()
    }
}
