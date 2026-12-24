import Foundation

/// Which pages the reader keeps ready around the page being read. Pure: it decides, the reader loads.
/// Pages are counted as pages of a chapter, never as the slices or halves a page is shown in.
struct PreloadWindow {
    struct Entry: Equatable {
        let chapterURL: String
        let index: Int
    }

    /// What to do with a page ahead.
    struct Step: Equatable {
        enum Action { case decode, download }
        let entry: Entry
        let action: Action
    }

    /// The numbers of pages to preload that the setting offers.
    static let range = 3...10
    /// Pages kept in memory behind the current one.
    static let behind = 3
    /// Pages this close ahead are also decoded, while they fit `decodedBudget`.
    static let decoded = 2
    /// Bytes the current page and the pages decoded ahead may take together, so they stay in the
    /// decoded cache (96 MiB) beside what is still on screen.
    static let decodedBudget = 64 << 20

    /// Pages after the current one, nearest first, across loaded chapters.
    let ahead: [Entry]
    /// Pages kept ahead at least, whatever `ahead` is: with preloading held back, several short webtoon
    /// pages or a spread can still be on screen below the current one.
    static let keptAhead = 3

    /// The current page, up to `behind` pages before it and at least `keptAhead` (or all of `ahead`) after it,
    /// across loaded chapters, from the current page outwards; of two pages as far away, the one ahead comes first.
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
        let keptRange = max(0, position - Self.behind)...keptLast
        kept = keptRange
            .sorted { (abs($0 - position), $0 < position ? 1 : 0) < (abs($1 - position), $1 < position ? 1 : 0) }
            .map { pages[$0] }
    }

    /// What to do with each page of `ahead`: the nearest `decoded` are decoded while they fit `decodedBudget`
    /// together with the current page, the rest only downloaded. `decodedBytes` is nil for a page of unknown
    /// size. From the first page that does not fit or is unknown, none is decoded.
    func plan(decodedBytes: (Entry) -> Int?) -> [Step] {
        var room = kept.first.flatMap(decodedBytes).map { Self.decodedBudget - $0 }
        return ahead.enumerated().map { number, entry in
            guard number < Self.decoded, let left = room, let bytes = decodedBytes(entry), bytes <= left else {
                room = nil
                return Step(entry: entry, action: .download)
            }
            room = left - bytes
            return Step(entry: entry, action: .decode)
        }
    }

    /// The bytes a page of `size` takes once decoded: at most `maxPixelWidth` across and, unless it is
    /// `sliced` (all slices are kept), at most `ImageLoader.maxPixelLength` on the longer side.
    static func decodedBytes(_ size: CGSize, maxPixelWidth: CGFloat, sliced: Bool) -> Int {
        guard size.width > 0, size.height > 0 else { return 0 }
        var scale = min(1, maxPixelWidth / size.width)
        if !sliced { scale = min(scale, ImageLoader.maxPixelLength / max(size.width, size.height)) }
        return Int((size.width * scale * size.height * scale * 4).rounded())
    }

    /// 1 when preloading is held back on cellular, else `setting` clamped to `range`.
    static func size(setting: Int, heldBack: Bool) -> Int {
        heldBack ? 1 : min(max(setting, range.lowerBound), range.upperBound)
    }
}
