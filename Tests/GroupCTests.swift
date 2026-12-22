import XCTest
@testable import Oolong

/// Group C: activity thread types, the forum head picture, and the
/// member sheet's answer.
final class GroupCTests: XCTestCase {

    // MARK: - Activity types {41, 76}

    func testActivityThreadTypes() {
        for (type, expected) in [(0, false), (41, true), (76, true), (42, false)] {
            var thread = ProtoWriter()
            thread.int64(1, 1)
            thread.int32(26, Int32(type))
            XCTAssertEqual(PbDecode.thread(thread.data).isActivity, expected, "thread_type \(type)")
        }
    }

    // MARK: - Forum head picture

    private func forumPage(headImgs: [[UInt8]], isAd: Bool = false) -> ForumPage {
        var forum = ProtoWriter()
        forum.int64(1, 52)
        forum.string(2, "测试")
        var head = ProtoWriter()
        for img in headImgs { head.message(3, img) }
        if isAd { head.int32(13, 1) }
        var data = ProtoWriter()
        data.message(2, forum.data)
        data.message(23, head.data)
        var outer = ProtoWriter()
        outer.message(2, data.data)
        return PbDecode.forumPage(outer.data)
    }

    private func headImg(url: String, playUrl: String = "", type: Int32) -> [UInt8] {
        var img = ProtoWriter()
        img.string(1, url)
        if !playUrl.isEmpty { img.string(25, playUrl) }
        img.int32(28, type)
        return img.data
    }

    func testHeadImagePicksFirstOwnPicture() {
        let page = forumPage(headImgs: [
            headImg(url: "https://example.com/gradient.png", type: 2),
            headImg(url: "https://example.com/ad.png", type: 3),
            headImg(url: "https://example.com/video.png", playUrl: "https://example.com/v.mp4", type: 1),
            headImg(url: "https://example.com/own.png", type: 1),
            headImg(url: "https://example.com/second.png", type: 1),
        ])
        XCTAssertEqual(page.forum?.headImage, "https://example.com/own.png")
    }

    func testHeadImageLeftOutForAdvertHead() {
        let page = forumPage(
            headImgs: [headImg(url: "https://example.com/own.png", type: 1)],
            isAd: true
        )
        XCTAssertNil(page.forum?.headImage)
    }

    func testHeadImageNilWithoutOwnPicture() {
        let page = forumPage(headImgs: [headImg(url: "https://example.com/gradient.png", type: 2)])
        XCTAssertNil(page.forum?.headImage)
    }

    // MARK: - Forum member

    func testForumMemberParses() {
        let json = """
        {"data":{"user_forum_info":{"is_follow":1,"follow_days":30,"sign_days":7,\
        "thread_num":12,"level_id":9,"level_name":"吧主","cur_score":450,"levelup_score":600}}}
        """
        let member = ForumMemberResult(json: Data(json.utf8)).member
        XCTAssertEqual(member?.level, 9)
        XCTAssertEqual(member?.levelName, "吧主")
        XCTAssertEqual(member?.score, 450)
        XCTAssertEqual(member?.levelUpScore, 600)
        XCTAssertEqual(member?.followedDays, 30)
        XCTAssertEqual(member?.signedDays, 7)
        XCTAssertEqual(member?.threadCount, 12)
    }

    func testForumMemberNotFollowingHasNoFollowedDays() {
        let json = """
        {"data":{"user_forum_info":{"is_follow":0,"follow_days":30,"level_id":1}}}
        """
        XCTAssertNil(ForumMemberResult(json: Data(json.utf8)).member?.followedDays)
    }

    func testForumMemberMissingIsNil() {
        XCTAssertNil(ForumMemberResult(json: Data("{}".utf8)).member)
        XCTAssertNil(ForumMemberResult(json: Data("not json".utf8)).member)
    }
}
