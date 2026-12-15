import Foundation

/// Which pages the reader keeps ready around the page being read. Pure: it decides, the reader loads.
/// Pages are counted as pages of a chapter, never as the slices or halves a page is shown in.
struct PreloadWindow {
    struct Entry: Equatable {
        let chapterURL: String
        let index: Int
    }

    /// The numbers of pages to preload that the setting offers.
    static let range = 3...10
    /// Pages kept in memory behind the current one.
    static let behind = 3
    /// Pages this close ahead are also decoded.
    static let decoded = 2

    /// Pages after the current one, nearest first, across loaded chapters.
    let ahead: [Entry]
    /// Pages kept ahead at least, whatever `ahead` is: with preloading held back, several short webtoon
    /// pages or a spread can still be on screen below the current one.
    static let keptAhead = 3

    /// The current page, up to `behind` pages before it and at least `keptAhead` (or all of `ahead`) after it,
    /// across loaded chapters, in reading order.
    let kept: [Entry]

    /// `chapters` is each loaded chapter's URL and page count, in reading order.
    init(chapters: [(url: String, pageCount: Int)], current: Entry, ahead count: Int) {
        var pages: [Entry] = []
        var position: Int?
        for chapter in chapters where chapter.pageCount > 0 {
            if chapter.url == current.chapterURL, position == nil {
                position = pages.count + min(max(current.index, 0), chapter.pageCount - 1)
            }
            pages += (0..<chapter.pageCount).map { Entry(chapterURL: chapter.url, index: $0) }
        }
        guard let position else {
            ahead = []
            kept = []
            return
        }
        let first = position + 1
        let last = min(position + max(count, 0), pages.count - 1)
        ahead = first <= last ? Array(pages[first...last]) : []
        let keptLast = min(position + max(count, Self.keptAhead), pages.count - 1)
        kept = Array(pages[max(0, position - Self.behind)...keptLast])
    }

    /// 1 when preloading is held back on cellular, else `setting` clamped to `range`.
    static func size(setting: Int, heldBack: Bool) -> Int {
        heldBack ? 1 : min(max(setting, range.lowerBound), range.upperBound)
    }
}
