import XCTest
@testable import Oolong

/// Private-message kinds: every kind is kept except the control kinds,
/// voices and unknown kinds stay raw, server events become tips, and a
/// picture send's content is built the way the server expects.
final class PrivateMessageTests: XCTestCase {

    private let owner: Int64 = 100
    private let peer: Int64 = 200

    private func item(
        type: Int, senderId: Int64 = 200, receiverId: Int64 = 100,
        content: String
    ) -> PrivateMessageItem? {
        PrivateMessageParsing.item(
            id: 1, type: type, senderId: senderId, receiverId: receiverId,
            content: content, time: 0, owner: owner
        )
    }

    // MARK: Keeping kinds

    func testControlKindsAreDropped() {
        for type in [22, 7, 10] {
            XCTAssertNil(item(type: type, content: "{}"), "type \(type)")
        }
    }

    func testTextAndTipAreKept() {
        XCTAssertEqual(item(type: 1, content: "hi")?.text, "hi")
        XCTAssertEqual(item(type: 1, content: "hi")?.peerId, peer)
        XCTAssertEqual(item(type: 30, content: "note")?.type, 30)
    }

    func testUnknownKindIsKeptRawAndUnsupported() {
        let kept = item(type: 99, content: "{\"x\":1}")
        XCTAssertEqual(kept?.type, 99)
        XCTAssertEqual(kept?.text, "{\"x\":1}")
        XCTAssertEqual(kept?.isUnsupported, true)
        XCTAssertEqual(kept?.previewText, "暂不支持的消息")
    }

    func testPictureParseFailureIsKeptUnsupported() {
        let kept = item(type: 2, content: "not json")
        XCTAssertEqual(kept?.type, 2)
        XCTAssertNil(kept?.picture)
        XCTAssertEqual(kept?.isUnsupported, true)
        XCTAssertEqual(kept?.previewText, "暂不支持的消息")
    }

    func testPictureIsKept() {
        let kept = item(
            type: 2,
            content: "[{\"big_src\":\"https://a/big.jpg\",\"src\":\"https://a/s.jpg\",\"bsize\":\"640,360\"}]"
        )
        XCTAssertEqual(kept?.picture, "https://a/big.jpg")
        XCTAssertEqual(kept?.pictureWidth, 640)
        XCTAssertEqual(kept?.pictureHeight, 360)
        XCTAssertEqual(kept?.text, "")
        XCTAssertEqual(kept?.previewText, "[图片]")
    }

    // MARK: Voice

    func testVoiceParsesAndPreviews() {
        let content = "[{\"voice_md5\":\"abc123\",\"during_time\":\"7\"}]"
        let kept = item(type: 3, content: content)
        XCTAssertEqual(kept?.text, content)
        XCTAssertEqual(kept?.voice?.md5, "abc123")
        XCTAssertEqual(kept?.voice?.seconds, 7)
        XCTAssertEqual(
            kept?.voice?.url?.absoluteString,
            "https://tiebac.baidu.com/c/p/voice?voice_md5=abc123&play_from=pb_voice_play"
        )
        XCTAssertEqual(kept?.isUnsupported, false)
        XCTAssertEqual(kept?.previewText, "[语音]")
    }

    func testVoiceNumericDurationAndMissingMd5() {
        XCTAssertEqual(
            PrivateMessageParsing.parseVoice("{\"voice_md5\":\"m\",\"during_time\":3}")?.seconds, 3
        )
        XCTAssertNil(PrivateMessageParsing.parseVoice("{\"during_time\":3}"))
        XCTAssertEqual(item(type: 3, content: "{}")?.isUnsupported, true)
    }

    // MARK: Events

    func testEventBecomesTip() {
        let kept = item(
            type: 11,
            content: "{\"eventId\":5,\"userMsg\":\"对方拒收\",\"eventParam\":{\"fromUid\":200,\"toUid\":100}}"
        )
        XCTAssertEqual(kept?.type, 30)
        XCTAssertEqual(kept?.text, "对方拒收")
        XCTAssertEqual(kept?.peerId, peer)
    }

    func testEventWithEmptyUserMsgIsDropped() {
        XCTAssertNil(item(
            type: 11,
            content: "{\"eventId\":5,\"userMsg\":\"\",\"eventParam\":{\"fromUid\":200,\"toUid\":100}}"
        ))
    }

    func testEventPeerFallsBackToEventParam() {
        // From nobody: the event names the other side.
        let kept = item(
            type: 42, senderId: 0, receiverId: 0,
            content: "{\"eventId\":5,\"userMsg\":\"note\",\"eventParam\":{\"fromUid\":200,\"toUid\":100}}"
        )
        XCTAssertEqual(kept?.peerId, peer)
        XCTAssertEqual(kept?.type, 30)
        // From the user themselves: still the other side.
        let own = item(
            type: 42, senderId: owner, receiverId: owner,
            content: "{\"eventId\":5,\"userMsg\":\"note\",\"eventParam\":{\"fromUid\":100,\"toUid\":200}}"
        )
        XCTAssertEqual(own?.peerId, peer)
    }

    func testNoticeWithoutEventIsTip() {
        let kept = item(type: 11, content: "plain notice")
        XCTAssertEqual(kept?.type, 30)
        XCTAssertEqual(kept?.text, "plain notice")
    }

    func testPlainKindsAreNotReadAsEvents() {
        let content = "{\"eventId\":5,\"userMsg\":\"x\"}"
        XCTAssertEqual(item(type: 1, content: content)?.type, 1)
        XCTAssertEqual(item(type: 1, content: content)?.text, content)
    }

    func testNoPeerIsDropped() {
        XCTAssertNil(item(type: 1, senderId: 0, receiverId: 0, content: "hi"))
    }

    // MARK: Unread

    func testOnlyTipsDoNotCountAsUnread() {
        XCTAssertFalse(PrivateMessageParsing.countsAsUnread(type: 30))
        for type in [1, 2, 3, 11, 99] {
            XCTAssertTrue(PrivateMessageParsing.countsAsUnread(type: type), "type \(type)")
        }
    }

    // MARK: Picture content

    func testPictureContentScalesShownSize() {
        let content = PrivateMessageParsing.pictureContent(
            picId: 12345, url: "https://a/big.jpg", width: 1280, height: 720
        )
        let entry = PrivateMessageParsing.jsonItem(content)
        XCTAssertEqual(entry?["bsize"] as? String, "640,360")
        XCTAssertEqual(entry?["big_size"] as? String, "1280,720")
        XCTAssertEqual(entry?["big_src"] as? String, "https://a/big.jpg")
        XCTAssertEqual(entry?["src"] as? String, "https://a/big.jpg")
        XCTAssertEqual(entry?["type"] as? String, "3")
        XCTAssertEqual((entry?["picId"] as? NSNumber)?.int64Value, 12345)
        // And it reads back as a picture message.
        XCTAssertEqual(PrivateMessageParsing.parsePicture(content)?.width, 640)
    }

    func testPictureContentSmallAndNoId() {
        let content = PrivateMessageParsing.pictureContent(
            picId: 0, url: "https://a/s.jpg", width: 320, height: 240
        )
        let entry = PrivateMessageParsing.jsonItem(content)
        XCTAssertEqual(entry?["bsize"] as? String, "320,240")
        XCTAssertNil(entry?["picId"])
        let negative = PrivateMessageParsing.pictureContent(
            picId: -1, url: "https://a/s.jpg", width: 100, height: 100
        )
        XCTAssertNil(PrivateMessageParsing.jsonItem(negative)?["picId"])
    }

    func testPictureContentRoundsShownSize() {
        // 1000x333 at 640/1000: 640 x 213.12 -> 213.
        let content = PrivateMessageParsing.pictureContent(
            picId: 1, url: "https://a/x.jpg", width: 1000, height: 333
        )
        XCTAssertEqual(
            PrivateMessageParsing.jsonItem(content)?["bsize"] as? String, "640,213"
        )
    }

    // MARK: Old saved data still decodes

    func testOutboxWithoutPictureFieldsDecodes() throws {
        let json = """
        {"recordId":7,"peerId":200,"text":"hi","time":1,"failed":true}
        """
        let decoded = try JSONDecoder().decode(
            PrivateOutboxItem.self, from: Data(json.utf8)
        )
        XCTAssertEqual(decoded.text, "hi")
        XCTAssertNil(decoded.pictureFile)
        XCTAssertNil(decoded.uploaded)
        XCTAssertFalse(decoded.isPicture)
    }
}
