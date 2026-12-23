import XCTest
@testable import Oolong

/// The thread-order, floor-link, copied-text and continue-reading pieces:
/// postUrl/DeepLink round trips, checkurl unwrapping, the floor filter in
/// the thread page decoder, the thread_sort migration, and the reading
/// place kept in the history.
final class GroupBTests: XCTestCase {

    // MARK: - postUrl / DeepLink

    func testPostUrlOpensThreadAtFloor() {
        XCTAssertEqual(postUrl(threadId: 1, postId: 2), "https://tieba.baidu.com/p/1?pid=2&cid=0#2")
        XCTAssertEqual(
            DeepLink.parse(URL(string: postUrl(threadId: 1, postId: 2))!),
            .thread(tid: 1, postId: 2, subPostId: nil)
        )
    }

    func testPostUrlOpensReplyInsideFloor() {
        XCTAssertEqual(postUrl(threadId: 1, postId: 2, subPostId: 3), "https://tieba.baidu.com/p/1?pid=2&cid=3#3")
        XCTAssertEqual(
            DeepLink.parse(URL(string: postUrl(threadId: 1, postId: 2, subPostId: 3))!),
            .thread(tid: 1, postId: 2, subPostId: 3)
        )
    }

    func testDeepLinkNamingNoFloorOpensThread() {
        XCTAssertEqual(
            DeepLink.parse(URL(string: "https://tieba.baidu.com/p/1?see_lz=0")!),
            .thread(tid: 1, postId: nil, subPostId: nil)
        )
        XCTAssertEqual(
            DeepLink.parse(URL(string: "https://tieba.baidu.com/p/1?pid=x&cid=3")!),
            .thread(tid: 1, postId: nil, subPostId: nil)
        )
        XCTAssertEqual(
            DeepLink.parse(URL(string: "https://tieba.baidu.com/p/1?cid=3")!),
            .thread(tid: 1, postId: nil, subPostId: nil)
        )
    }

    func testDeepLinkHostsMatchedWhole() {
        XCTAssertNil(DeepLink.parse(URL(string: "https://tieba.baidu.com.example.com/p/1?pid=2")!))
        XCTAssertNil(DeepLink.parse(URL(string: "https://faketieba.baidu.com/p/1?pid=2")!))
        XCTAssertEqual(
            DeepLink.parse(URL(string: "https://wapp.baidu.com/p/1?pid=2")!),
            .thread(tid: 1, postId: 2, subPostId: nil)
        )
    }

    // MARK: - copiedText

    private func link(_ text: String, _ url: String) -> RichContent {
        RichContent(type: 1, text: text, link: url, src: "", bigSrc: "", width: 0, height: 0)
    }

    private func plain(_ text: String) -> RichContent {
        RichContent(type: 0, text: text, link: "", src: "", bigSrc: "", width: 0, height: 0)
    }

    func testRealAddressUnwrapsCheckPage() {
        XCTAssertEqual(
            realAddress("https://tieba.baidu.com/mo/q/checkurl?url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1&urlrefer=x"),
            "https://example.com/a?b=1"
        )
        XCTAssertEqual(
            realAddress("http://tieba.baidu.com/mo/q/checkurl?url=http%3A%2F%2Fhttps%3A%2F%2Fexample.com%2F"),
            "https://example.com/"
        )
        XCTAssertEqual(realAddress("https://example.com/"), "https://example.com/")
        XCTAssertEqual(realAddress("tiebaapp://router/portal"), "tiebaapp://router/portal")
    }

    func testCopiedTextCarriesLinkAddresses() {
        let contents = [
            plain("看"),
            link("安装包", "https://example.com/a.apk"),
            plain("和"),
            link("example.com/very...", "https://example.com/very/long"),
        ]
        XCTAssertEqual(contents.copiedText, "看安装包 https://example.com/a.apk 和https://example.com/very/long")
    }

    func testCopiedTextUnwrapsCheckPageAndNamesMisleadingHost() {
        let checked = [link("点这里", "https://tieba.baidu.com/mo/q/checkurl?url=https%3A%2F%2Fexample.com%2Fa")]
        XCTAssertEqual(checked.copiedText, "点这里 https://example.com/a")
        // The text reads as an address on another site than it leads to:
        // both the shown address and the real one are copied.
        let misleading = [link("example.com", "https://other.example.net/a")]
        XCTAssertEqual(misleading.copiedText, "example.com https://other.example.net/a")
        // Same site, shown cut short: the whole address alone.
        let sameSite = [link("www.example.com/very...", "https://example.com/very/long")]
        XCTAssertEqual(sameSite.copiedText, "https://example.com/very/long")
    }

    func testIsAddressLike() {
        XCTAssertTrue(isAddressLike("example.com"))
        XCTAssertTrue(isAddressLike("https://www.example.com/a?b=1"))
        XCTAssertFalse(isAddressLike("安装包"))
        XCTAssertFalse(isAddressLike("example"))
    }

    // MARK: - Floor filter / hasMore

    private func threadPageBytes(floors: [Int], hasMore: Bool) -> [UInt8] {
        var page = ProtoWriter()
        page.int32(3, 2)   // current_page
        page.int32(5, 6)   // total_page
        page.int32(6, hasMore ? 1 : 0)
        var data = ProtoWriter()
        data.message(3, page.data)
        for (index, floor) in floors.enumerated() {
            var post = ProtoWriter()
            post.int64(1, Int64(index + 1))
            post.int32(3, Int32(floor))
            data.message(6, post.data)
        }
        var outer = ProtoWriter()
        outer.message(2, data.data)
        return outer.data
    }

    func testFloorZeroDroppedExceptInRecommended() {
        let bytes = threadPageBytes(floors: [1, 0, 2, 3], hasMore: true)
        XCTAssertEqual(PbDecode.threadPage(bytes, sortType: 0).posts.map { $0.floor }, [1, 2, 3])
        XCTAssertEqual(PbDecode.threadPage(bytes, sortType: 1).posts.map { $0.floor }, [1, 2, 3])
        XCTAssertEqual(PbDecode.threadPage(bytes, sortType: 2).posts.map { $0.floor }, [1, 0, 2, 3])
    }

    func testHasMoreNeedsRepliesPastOpeningPost() {
        // A page of only adverts is not the end of the thread.
        XCTAssertTrue(PbDecode.threadPage(threadPageBytes(floors: [0, 0], hasMore: true)).page.hasMore)
        XCTAssertFalse(PbDecode.threadPage(threadPageBytes(floors: [1], hasMore: true)).page.hasMore)
        XCTAssertFalse(PbDecode.threadPage(threadPageBytes(floors: [1, 2], hasMore: false)).page.hasMore)
    }

    func testThreadPagePickAndReplyCount() {
        func bytes(sortTypes: [Int]) -> [UInt8] {
            var thread = ProtoWriter()
            thread.int64(1, 42)
            thread.int32(4, 8)   // reply_num, first floor included
            var data = ProtoWriter()
            data.message(8, thread.data)
            for sortType in sortTypes {
                var sort = ProtoWriter()
                sort.int32(1, Int32(sortType))
                data.message(49, sort.data)
            }
            var outer = ProtoWriter()
            outer.message(2, data.data)
            return outer.data
        }
        // No sort list, or one holding 推荐 (2): the server has its pick.
        XCTAssertTrue(PbDecode.threadPage(bytes(sortTypes: [])).hasPick)
        XCTAssertTrue(PbDecode.threadPage(bytes(sortTypes: [0, 1, 2])).hasPick)
        XCTAssertFalse(PbDecode.threadPage(bytes(sortTypes: [0, 1])).hasPick)
        // The page counts the first floor, lists don't.
        XCTAssertEqual(PbDecode.threadPage(bytes(sortTypes: [])).thread?.replyNum, 7)
    }

    // MARK: - thread_sort migration

    func testThreadSortMigratesDescSwitch() {
        let defaults = UserDefaults.standard
        let savedSort = defaults.object(forKey: "thread_sort")
        let savedDesc = defaults.object(forKey: "thread_desc_sort")
        defer {
            if let savedSort { defaults.set(savedSort, forKey: "thread_sort") }
            else { defaults.removeObject(forKey: "thread_sort") }
            if let savedDesc { defaults.set(savedDesc, forKey: "thread_desc_sort") }
            else { defaults.removeObject(forKey: "thread_desc_sort") }
        }
        defaults.removeObject(forKey: "thread_sort")
        defaults.set(true, forKey: "thread_desc_sort")
        XCTAssertEqual(SettingsStore.shared.threadSort, 1)
        defaults.set(false, forKey: "thread_desc_sort")
        XCTAssertEqual(SettingsStore.shared.threadSort, 0)
        SettingsStore.shared.threadSort = 2
        XCTAssertEqual(SettingsStore.shared.threadSort, 2)
    }

    // MARK: - Reading place

    func testHistoryEntryDecodesWithoutPlace() throws {
        let json = """
        [{"threadId":7,"title":"标题","forumId":1,"forumName":"吧","authorId":2,\
        "authorName":"阿明","authorPortrait":"","createTime":0,"visitedAt":0}]
        """
        let entries = try JSONDecoder().decode([ThreadHistoryEntry].self, from: Data(json.utf8))
        XCTAssertEqual(entries.count, 1)
        XCTAssertNil(entries[0].readPostId)
        XCTAssertNil(entries[0].readFloor)
    }

    func testReadingPlaceKeptAndMoved() {
        let settings = SettingsStore.shared
        let savedRecord = settings.recordThreadHistory
        let savedIncognito = settings.incognito
        settings.recordThreadHistory = true
        settings.incognito = false
        let thread = ThreadSummary(
            id: 987_654_321, title: "标题", replyNum: 0, viewNum: 0, agreeNum: 0,
            commentNum: 0, createTime: 0, isTop: false, isGood: false,
            author: nil, abstracts: [], forumId: 1, forumName: "吧"
        )
        defer {
            if let entry = ThreadHistory.load().first(where: { $0.threadId == thread.id }) {
                ThreadHistory.remove(entry)
            }
            settings.recordThreadHistory = savedRecord
            settings.incognito = savedIncognito
        }
        ThreadHistory.record(thread: thread, forumName: "吧",
                             readPostId: 100, readFloor: 10, readSeeLz: false, readInOrder: true)
        XCTAssertNil(ThreadHistory.place(threadId: thread.id))
        ThreadHistory.record(thread: thread, forumName: "吧",
                             readPostId: 3000, readFloor: 300, readSeeLz: true, readInOrder: true)
        XCTAssertEqual(ThreadHistory.place(threadId: thread.id)?.postId, 3000)
        XCTAssertEqual(ThreadHistory.place(threadId: thread.id)?.floor, 300)
        XCTAssertEqual(ThreadHistory.place(threadId: thread.id)?.seeLz, true)
        // A glance at the top, and a read in another order, leave the place.
        ThreadHistory.record(thread: thread, forumName: "吧")
        ThreadHistory.record(thread: thread, forumName: "吧",
                             readPostId: 4800, readFloor: 480, readSeeLz: false, readInOrder: false)
        XCTAssertEqual(ThreadHistory.place(threadId: thread.id)?.floor, 300)
        // Reading on in order moves it.
        ThreadHistory.record(thread: thread, forumName: "吧",
                             readPostId: 2000, readFloor: 20, readSeeLz: false, readInOrder: true)
        XCTAssertEqual(ThreadHistory.place(threadId: thread.id)?.floor, 20)
    }
}
