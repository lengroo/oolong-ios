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
final class SessionStore {
    static let shared = SessionStore()

    private let listKey = "session.accounts"
    private let currentKey = "session.currentUid"
    private let defaults = UserDefaults.standard

    private(set) var accounts: [Session] = []
    private(set) var session: Session?

    init() {
        load()
    }

    private func load() {
        if let data = defaults.data(forKey: listKey),
           let decoded = try? JSONDecoder().decode([Session].self, from: data) {
            accounts = decoded
        }
        let current = defaults.string(forKey: currentKey)
        session = accounts.first { $0.id == current } ?? accounts.first
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(accounts) {
            defaults.set(data, forKey: listKey)
        }
        defaults.set(session?.id, forKey: currentKey)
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
