import XCTest
@testable import Oolong

/// The picture disk cache: bytes written once are read back on the next launch, one URL
/// never overwrites another, and 清理缓存 really empties it.
final class ImageDiskCacheTests: XCTestCase {
    private let first = URL(string: "https://static.tieba.baidu.com/tb/editor/images/client/image_emoticon1.png")!
    private let second = URL(string: "https://imgsrc.baidu.com/forum/pic/item/abc.jpg")!

    override func setUp() {
        super.setUp()
        ImageDiskCache.shared.removeAll()
    }

    override func tearDown() {
        ImageDiskCache.shared.removeAll()
        super.tearDown()
    }

    func testStoredBytesComeBack() throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        ImageDiskCache.shared.store(bytes, for: first)
        XCTAssertEqual(ImageDiskCache.shared.data(for: first), bytes)
    }

    func testURLsDoNotCollide() {
        ImageDiskCache.shared.store(Data("one".utf8), for: first)
        ImageDiskCache.shared.store(Data("two".utf8), for: second)
        XCTAssertEqual(ImageDiskCache.shared.data(for: first), Data("one".utf8))
        XCTAssertEqual(ImageDiskCache.shared.data(for: second), Data("two".utf8))
    }

    func testUnknownURLIsNil() {
        XCTAssertNil(ImageDiskCache.shared.data(for: first))
    }

    func testEmptyDataIsNotStored() {
        ImageDiskCache.shared.store(Data(), for: first)
        XCTAssertNil(ImageDiskCache.shared.data(for: first))
        XCTAssertEqual(ImageDiskCache.shared.totalBytes(), 0)
    }

    func testRemoveAllEmptiesTheFolder() {
        ImageDiskCache.shared.store(Data(repeating: 7, count: 1024), for: first)
        XCTAssertGreaterThan(ImageDiskCache.shared.totalBytes(), 0)
        ImageDiskCache.shared.removeAll()
        XCTAssertEqual(ImageDiskCache.shared.totalBytes(), 0)
        XCTAssertNil(ImageDiskCache.shared.data(for: first))
    }

    func testStoringAgainReplacesTheBytes() {
        ImageDiskCache.shared.store(Data("old".utf8), for: first)
        ImageDiskCache.shared.store(Data("new".utf8), for: first)
        XCTAssertEqual(ImageDiskCache.shared.data(for: first), Data("new".utf8))
    }
}
