import XCTest
@testable import Oolong

/// The account archive lives in the Keychain now, so the two things that can go wrong are
/// a reload losing the accounts and the old clear-text UserDefaults copy staying behind.
final class SessionStoreTests: XCTestCase {

    private func makeSession(bduss: String, uid: String, name: String) -> Session {
        Session(
            bduss: bduss,
            stoken: "STOKEN",
            zid: nil,
            uid: uid,
            userName: name,
            portrait: "tb.1.portrait",
            tbs: "tbs",
            cookie: nil,
            baiduId: nil
        )
    }

    /// A Keychain service and a defaults suite of their own, so a test never touches the
    /// account the app itself keeps.
    private func makeScratch() -> (service: String, defaults: UserDefaults) {
        let service = "oolong.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: "oolong.tests.\(UUID().uuidString)")!
        return (service, defaults)
    }

    private func requireKeychain(_ service: String) throws {
        guard KeychainStore.set(Data("probe".utf8), account: "probe", service: service) else {
            throw XCTSkip("这台机器的 Keychain 不可用，跳过")
        }
        KeychainStore.remove(account: "probe", service: service)
    }

    func testAccountsSurviveAReload() throws {
        let scratch = makeScratch()
        try requireKeychain(scratch.service)
        defer { KeychainStore.remove(account: "accounts", service: scratch.service) }

        let store = SessionStore(service: scratch.service, defaults: scratch.defaults)
        store.save(makeSession(bduss: "BDUSS-1", uid: "100", name: "甲"))
        store.save(makeSession(bduss: "BDUSS-2", uid: "200", name: "乙"))
        XCTAssertEqual(store.accounts.count, 2)
        XCTAssertEqual(store.session?.uid, "200")

        let reloaded = SessionStore(service: scratch.service, defaults: scratch.defaults)
        XCTAssertEqual(reloaded.accounts.map(\.uid), ["100", "200"])
        XCTAssertEqual(reloaded.session?.bduss, "BDUSS-2")
    }

    func testSwitchingAccountsPersistsTheCurrentOne() throws {
        let scratch = makeScratch()
        try requireKeychain(scratch.service)
        defer { KeychainStore.remove(account: "accounts", service: scratch.service) }

        let store = SessionStore(service: scratch.service, defaults: scratch.defaults)
        store.save(makeSession(bduss: "BDUSS-1", uid: "100", name: "甲"))
        store.save(makeSession(bduss: "BDUSS-2", uid: "200", name: "乙"))
        store.switchTo("100")

        let reloaded = SessionStore(service: scratch.service, defaults: scratch.defaults)
        XCTAssertEqual(reloaded.session?.uid, "100")
    }

    func testSigningOutRemovesTheAccountEverywhere() throws {
        let scratch = makeScratch()
        try requireKeychain(scratch.service)
        defer { KeychainStore.remove(account: "accounts", service: scratch.service) }

        let store = SessionStore(service: scratch.service, defaults: scratch.defaults)
        store.save(makeSession(bduss: "BDUSS-1", uid: "100", name: "甲"))
        store.save(makeSession(bduss: "BDUSS-2", uid: "200", name: "乙"))
        store.remove("200")

        XCTAssertEqual(store.accounts.map(\.uid), ["100"])
        let reloaded = SessionStore(service: scratch.service, defaults: scratch.defaults)
        XCTAssertEqual(reloaded.accounts.map(\.uid), ["100"])
    }

    /// A build before the Keychain move kept the accounts in UserDefaults; the first launch
    /// of this build has to read them, move them over, and delete the clear-text copy.
    func testLegacyDefaultsArchiveMovesToKeychainAndIsDeleted() throws {
        let scratch = makeScratch()
        try requireKeychain(scratch.service)
        defer { KeychainStore.remove(account: "accounts", service: scratch.service) }

        let legacy = [
            makeSession(bduss: "BDUSS-OLD", uid: "300", name: "老账号"),
            makeSession(bduss: "BDUSS-OLD-2", uid: "400", name: "另一个"),
        ]
        let data = try JSONEncoder().encode(legacy)
        scratch.defaults.set(data, forKey: "session.accounts")
        scratch.defaults.set("400", forKey: "session.currentUid")

        let store = SessionStore(service: scratch.service, defaults: scratch.defaults)
        XCTAssertEqual(store.accounts.count, 2)
        XCTAssertEqual(store.session?.uid, "400", "当前账号也要跟着迁移")

        XCTAssertNotNil(KeychainStore.data(account: "accounts", service: scratch.service))
        XCTAssertNil(scratch.defaults.data(forKey: "session.accounts"), "明文副本必须删掉")
        XCTAssertNil(scratch.defaults.string(forKey: "session.currentUid"))

        // The next launch reads the Keychain item, not UserDefaults.
        let reloaded = SessionStore(service: scratch.service, defaults: scratch.defaults)
        XCTAssertEqual(reloaded.accounts.count, 2)
        XCTAssertEqual(reloaded.session?.bduss, "BDUSS-OLD-2")
    }
}
