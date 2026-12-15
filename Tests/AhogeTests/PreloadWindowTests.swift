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
        XCTAssertEqual(window.kept, entries("a", 7...13))
    }

    func testKeepsPagesBehindAcrossAChapterStart() {
        let window = PreloadWindow(chapters: [("a", 10), ("b", 8)], current: entry("b", 1), ahead: 2)
        XCTAssertEqual(window.kept, [entry("a", 8), entry("a", 9), entry("b", 0), entry("b", 1), entry("b", 2), entry("b", 3), entry("b", 4)])
    }

    func testKeepsFewerBehindAtTheStart() {
        let window = PreloadWindow(chapters: [("a", 20)], current: entry("a", 1), ahead: 2)
        XCTAssertEqual(window.kept, entries("a", 0...4))
    }

    func testKeepsThreeAheadEvenWhenAheadIsOne() {
        let window = PreloadWindow(chapters: [("a", 20)], current: entry("a", 10), ahead: 1)
        XCTAssertEqual(window.ahead, [entry("a", 11)])
        XCTAssertEqual(window.kept, entries("a", 7...13))
        let end = PreloadWindow(chapters: [("a", 12)], current: entry("a", 10), ahead: 1)
        XCTAssertEqual(end.ahead, [entry("a", 11)])
        XCTAssertEqual(end.kept, entries("a", 7...11))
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
        XCTAssertEqual(past.kept, entries("a", 6...9))
        let before = PreloadWindow(chapters: [("a", 10)], current: entry("a", -4), ahead: 2)
        XCTAssertEqual(before.ahead, entries("a", 1...2))
    }
}
