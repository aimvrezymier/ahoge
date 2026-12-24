import XCTest
@testable import Ahoge

final class PreloadWindowTests: XCTestCase {
    private func entry(_ chapter: String, _ index: Int) -> PreloadWindow.Entry {
        PreloadWindow.Entry(chapterURL: chapter, index: index)
    }

    private func entries(_ chapter: String, _ range: ClosedRange<Int>) -> [PreloadWindow.Entry] {
        range.map { entry(chapter, $0) }
    }

    func testAheadIsNearestFirst() {
        let window = PreloadWindow(chapters: [("a", 20)], current: entry("a", 4), ahead: 5)
        XCTAssertEqual(window.ahead, entries("a", 5...9))
    }

    func testMovingOnePageAddsExactlyOnePage() {
        let before = PreloadWindow(chapters: [("a", 20)], current: entry("a", 4), ahead: 5)
        let after = PreloadWindow(chapters: [("a", 20)], current: entry("a", 5), ahead: 5)
        XCTAssertEqual(Array(after.ahead.dropLast()), Array(before.ahead.dropFirst()))
        XCTAssertEqual(after.ahead.last, entry("a", 10))
        XCTAssertEqual(after.ahead.filter { !before.ahead.contains($0) }, [entry("a", 10)])
    }

    func testContinuesIntoTheNextChapter() {
        let window = PreloadWindow(chapters: [("a", 10), ("b", 8)], current: entry("a", 8), ahead: 4)
        XCTAssertEqual(window.ahead, [entry("a", 9), entry("b", 0), entry("b", 1), entry("b", 2)])
    }

    func testStopsAtTheLastLoadedPage() {
        let window = PreloadWindow(chapters: [("a", 10)], current: entry("a", 8), ahead: 5)
        XCTAssertEqual(window.ahead, [entry("a", 9)])
    }

    func testKeepsThreeBehind() {
        let window = PreloadWindow(chapters: [("a", 20)], current: entry("a", 10), ahead: 3)
        XCTAssertEqual(window.kept, [10, 11, 9, 12, 8, 13, 7].map { entry("a", $0) })
    }

    func testKeepsPagesBehindAcrossAChapterStart() {
        let window = PreloadWindow(chapters: [("a", 10), ("b", 8)], current: entry("b", 1), ahead: 2)
        XCTAssertEqual(window.kept, [entry("b", 1), entry("b", 2), entry("b", 0), entry("b", 3), entry("a", 9), entry("b", 4), entry("a", 8)])
    }

    func testNearestFirstGoesOutwardsFromTheCurrentPage() {
        let window = PreloadWindow(chapters: [("a", 20)], current: entry("a", 10), ahead: 4)
        XCTAssertEqual(window.kept, [10, 11, 9, 12, 8, 13, 7, 14].map { entry("a", $0) })
    }

    // MARK: Decode budget

    /// The plan for the pages after page 0, given the sizes of page 0 and the pages after it (nil is unknown).
    private func plan(_ sizes: [CGSize?]) -> [PreloadWindow.Step.Action] {
        let window = PreloadWindow(chapters: [("a", sizes.count)], current: entry("a", 0), ahead: sizes.count - 1)
        let steps = window.plan { entry in
            sizes[entry.index].map { PreloadWindow.decodedBytes($0, maxPixelWidth: 1179, sliced: true) }
        }
        // Every page ahead is in the plan, nearest first.
        XCTAssertEqual(steps.map(\.entry), window.ahead)
        return steps.map(\.action)
    }

    private let normal = CGSize(width: 1179, height: 1700)
    /// 1179 × 8000 × 4 B is 36 MiB.
    private let tall = CGSize(width: 1179, height: 8000)

    func testTwoNormalPagesAreDecodedAndTheRestDownloaded() {
        XCTAssertEqual(plan([normal, normal, normal, normal]), [.decode, .decode, .download])
        XCTAssertEqual(plan([normal, normal]), [.decode])
    }

    func testTallPagesThatDoNotFitAreOnlyDownloaded() {
        XCTAssertEqual(plan([tall, tall, tall]), [.download, .download])
        XCTAssertEqual(plan([normal, tall, tall]), [.decode, .download])
        // A page past one that does not fit is not decoded in its place.
        XCTAssertEqual(plan([tall, tall, normal]), [.download, .download])
    }

    func testAPageOfUnknownSizeIsDownloadedFirstAndDecodedOnceKnown() {
        XCTAssertEqual(plan([nil, normal, normal]), [.download, .download])
        XCTAssertEqual(plan([normal, nil, normal]), [.download, .download])
        XCTAssertEqual(plan([normal, normal, nil]), [.decode, .download])
        XCTAssertEqual(plan([normal, normal, normal]), [.decode, .decode])
    }

    func testDecodedBytesFollowTheDecodeLimits() {
        let size = CGSize(width: 2000, height: 16000)
        XCTAssertEqual(PreloadWindow.decodedBytes(size, maxPixelWidth: 1000, sliced: true), 1000 * 8000 * 4)
        XCTAssertEqual(PreloadWindow.decodedBytes(size, maxPixelWidth: 2048, sliced: false), 512 * 4096 * 4)
    }

    func testKeepsFewerBehindAtTheStart() {
        let window = PreloadWindow(chapters: [("a", 20)], current: entry("a", 1), ahead: 2)
        XCTAssertEqual(window.kept, [1, 2, 0, 3, 4].map { entry("a", $0) })
    }

    func testKeepsThreeAheadEvenWhenAheadIsOne() {
        let window = PreloadWindow(chapters: [("a", 20)], current: entry("a", 10), ahead: 1)
        XCTAssertEqual(window.ahead, [entry("a", 11)])
        XCTAssertEqual(window.kept, [10, 11, 9, 12, 8, 13, 7].map { entry("a", $0) })
        let end = PreloadWindow(chapters: [("a", 12)], current: entry("a", 10), ahead: 1)
        XCTAssertEqual(end.ahead, [entry("a", 11)])
        XCTAssertEqual(end.kept, [10, 11, 9, 8, 7].map { entry("a", $0) })
    }

    func testSizeIsClampedToTheRange() {
        XCTAssertEqual(PreloadWindow.size(setting: 1, heldBack: false), 3)
        XCTAssertEqual(PreloadWindow.size(setting: 99, heldBack: false), 10)
        XCTAssertEqual(PreloadWindow.size(setting: 5, heldBack: false), 5)
    }

    func testHeldBackGivesOne() {
        XCTAssertEqual(PreloadWindow.size(setting: 8, heldBack: true), 1)
    }

    func testUnknownChapterOrNoChaptersGiveNothing() {
        let unknown = PreloadWindow(chapters: [("a", 10)], current: entry("x", 0), ahead: 5)
        XCTAssertEqual(unknown.ahead, [])
        XCTAssertEqual(unknown.kept, [])
        let none = PreloadWindow(chapters: [], current: entry("a", 0), ahead: 5)
        XCTAssertEqual(none.ahead, [])
        XCTAssertEqual(none.kept, [])
    }

    func testCurrentIndexOutsideTheChapterIsClamped() {
        let past = PreloadWindow(chapters: [("a", 10)], current: entry("a", 50), ahead: 5)
        XCTAssertEqual(past.ahead, [])
        XCTAssertEqual(past.kept, [9, 8, 7, 6].map { entry("a", $0) })
        let before = PreloadWindow(chapters: [("a", 10)], current: entry("a", -4), ahead: 2)
        XCTAssertEqual(before.ahead, entries("a", 1...2))
    }
}
