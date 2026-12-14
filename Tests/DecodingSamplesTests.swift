import XCTest
@testable import Oolong

/// Format tests for the hand-written protobuf decoders.
///
/// The bytes are built with ProtoWriter using the field numbers from the .proto files, then
/// read back with PbDecode — the same round trip a real response takes. A wrong field number
/// or wire type fails here instead of showing up as a blank list on the phone, and a change
/// to a decoder has a sample that says what it must still read.
final class DecodingSamplesTests: XCTestCase {

    func testPageReadsPagingFields() {
        var body = ProtoWriter()
        body.int32(3, 2)   // current_page
        body.int32(4, 57)  // total_count
        body.int32(5, 6)   // total_page
        body.int32(6, 1)   // has_more

        let page = PbDecode.page(body.data)
        XCTAssertEqual(page.currentPage, 2)
        XCTAssertEqual(page.totalCount, 57)
        XCTAssertEqual(page.totalPage, 6)
        XCTAssertTrue(page.hasMore)
    }

    func testPageDefaultsToNoMoreWhenServerSendsNothing() {
        let page = PbDecode.page([])
        XCTAssertEqual(page.currentPage, 0)
        XCTAssertFalse(page.hasMore)
    }

    func testSubPostReadsAuthorAgreeAndLocation() {
        var user = ProtoWriter()
        user.int64(2, 42)
        user.string(3, "阿明")
        user.string(5, "tb.1.abc")

        var agree = ProtoWriter()
        agree.uint32(1, 3)  // agree_num
        agree.uint32(2, 1)  // has_agree

        var lbs = ProtoWriter()
        lbs.string(3, "北京")

        var content = ProtoWriter()
        content.int32(1, 0)  // plain text
        content.string(2, "楼中楼一句话")

        var sub = ProtoWriter()
        sub.uint64(1, 9001)
        sub.message(2, content.data)
        sub.uint32(3, 1_700_000_000)
        sub.uint32(6, 2)  // floor
        sub.message(7, user.data)
        sub.message(9, agree.data)
        sub.message(10, lbs.data)

        let post = PbDecode.subPost(sub.data)
        XCTAssertEqual(post.id, 9001)
        XCTAssertEqual(post.floor, 2)
        XCTAssertEqual(post.author?.name, "阿明")
        XCTAssertEqual(post.agreeNum, 3)
        XCTAssertTrue(post.hasAgree)
        XCTAssertEqual(post.location, "北京")
        XCTAssertEqual(post.text, "楼中楼一句话")
    }

    func testSubPostFallsBackToTheResponseUserTable() {
        var user = ProtoWriter()
        user.int64(2, 42)
        user.string(3, "阿明")

        var sub = ProtoWriter()
        sub.uint64(1, 9002)
        sub.int64(4, 42)  // author_id, resolved through the page's user list

        let post = PbDecode.subPost(
            sub.data,
            users: [42: TiebaUser(id: 42, name: "阿明", nameShow: "", portrait: "", level: 0)]
        )
        XCTAssertEqual(post.author?.id, 42)
    }

    /// PbFloorResponseData: the response body is field 2, the page is 1 and the replies are 4.
    func testFloorPageKeepsSubPostsInOrder() {
        var first = ProtoWriter()
        first.uint64(1, 1)
        first.uint32(6, 1)

        var second = ProtoWriter()
        second.uint64(1, 2)
        second.uint32(6, 2)

        var page = ProtoWriter()
        page.int32(3, 1)
        page.int32(6, 0)

        var body = ProtoWriter()
        body.message(1, page.data)
        body.message(4, first.data)
        body.message(4, second.data)

        var response = ProtoWriter()
        response.message(2, body.data)

        let decoded = PbDecode.floorPage(response.data)
        XCTAssertEqual(decoded.posts.map(\.floor), [1, 2])
        XCTAssertEqual(decoded.page.currentPage, 1)
        XCTAssertFalse(decoded.page.hasMore)
    }

    /// AddPostResponseData: the ids come as strings, which is the classic 230271 trap.
    func testAddPostReadsStringIds() {
        var inner = ProtoWriter()
        inner.string(2, "8123456789")  // tid
        inner.string(3, "9001122334")  // pid
        inner.string(5, "回复成功")

        var body = ProtoWriter()
        body.message(2, inner.data)

        let result = PbDecode.addPost(body.data)
        XCTAssertEqual(result.threadId, 8123456789)
        XCTAssertEqual(result.postId, 9001122334)
        XCTAssertEqual(result.message, "回复成功")
        XCTAssertNil(result.captcha)
    }

    func testAddPostWithoutIdsStaysZeroInsteadOfCrashing() {
        var inner = ProtoWriter()
        inner.string(2, "not-a-number")
        var body = ProtoWriter()
        body.message(2, inner.data)

        let result = PbDecode.addPost(body.data)
        XCTAssertEqual(result.threadId, 0)
        XCTAssertEqual(result.postId, 0)
    }

    func testUserInfoReadsNestedUser() {
        var user = ProtoWriter()
        user.int64(2, 77)
        user.string(3, "贴吧用户")
        user.string(5, "tb.1.xyz")
        user.int32(23, 9)
        user.int32(30, 12)  // fans
        user.string(34, "签名")

        var data = ProtoWriter()
        data.message(1, user.data)

        var response = ProtoWriter()
        response.message(2, data.data)

        let decoded = PbDecode.userInfo(response.data)
        XCTAssertEqual(decoded?.id, 77)
        XCTAssertEqual(decoded?.name, "贴吧用户")
        XCTAssertEqual(decoded?.level, 9)
        XCTAssertEqual(decoded?.fansNum, 12)
        XCTAssertEqual(decoded?.intro, "签名")
    }
}
