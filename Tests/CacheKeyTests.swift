import XCTest
@testable import Oolong

/// The page cache key has to tell apart everything that changes the page:
/// 精华 and 热门 share sort -1 and differ only in tab, and a page carries
/// the signed-in account's like/follow marks.
final class CacheKeyTests: XCTestCase {

    func testGoodAndHotTabsDoNotCollide() {
        let good = CacheKey.threads(forum: "孙笑川", page: 2, sort: -1, onlyAuthor: false,
                                    tabId: 301, tabType: 12, account: "100")
        let hot = CacheKey.threads(forum: "孙笑川", page: 2, sort: -1, onlyAuthor: false,
                                   tabId: 1, tabType: 13, account: "100")
        XCTAssertNotEqual(good, hot)
    }

    func testLatestTabDiffersFromFixedTabs() {
        let latest = CacheKey.threads(forum: "孙笑川", page: 1, sort: 0, onlyAuthor: false,
                                      account: "100")
        let good = CacheKey.threads(forum: "孙笑川", page: 1, sort: -1, onlyAuthor: false,
                                    tabId: 301, tabType: 12, account: "100")
        XCTAssertNotEqual(latest, good)
    }

    func testAccountsDoNotCollide() {
        let first = CacheKey.threads(forum: "孙笑川", page: 1, sort: 0, onlyAuthor: false,
                                     account: "100")
        let second = CacheKey.threads(forum: "孙笑川", page: 1, sort: 0, onlyAuthor: false,
                                      account: "200")
        let anon = CacheKey.threads(forum: "孙笑川", page: 1, sort: 0, onlyAuthor: false,
                                    account: CacheKey.accountTag(uid: "", bduss: nil))
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(first, anon)
    }

    func testPostPagesArePerAccount() {
        let first = CacheKey.posts(thread: 42, page: 1, sort: 0, onlyAuthor: false, account: "100")
        let second = CacheKey.posts(thread: 42, page: 1, sort: 0, onlyAuthor: false, account: "200")
        XCTAssertNotEqual(first, second)
    }

    func testAccountTag() {
        XCTAssertEqual(CacheKey.accountTag(uid: "100", bduss: "BDUSS"), "100")
        XCTAssertEqual(CacheKey.accountTag(uid: "", bduss: nil), "anon")
        XCTAssertEqual(CacheKey.accountTag(uid: "", bduss: ""), "anon")
        // No uid: a stable hash tag, never the credential itself.
        let tag = CacheKey.accountTag(uid: "", bduss: "BDUSS-SECRET")
        XCTAssertEqual(tag, CacheKey.accountTag(uid: "", bduss: "BDUSS-SECRET"))
        XCTAssertFalse(tag.contains("BDUSS"))
        XCTAssertNotEqual(tag, CacheKey.accountTag(uid: "", bduss: "BDUSS-OTHER"))
    }
}
