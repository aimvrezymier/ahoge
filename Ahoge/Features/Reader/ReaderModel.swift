import Foundation

@MainActor
final class ReaderModel: ObservableObject {
    struct Section: Identifiable {
        let chapter: ChapterRecord
        let pages: [SourcePage]
        var id: String { chapter.url }
    }

    /// How pages become scroll items, from the reader's settings.
    struct Layout: Equatable {
        /// Wide pages become two items, one per half.
        var splitWide = false
        /// Pages are paired into two-page spreads.
        var dualPage = false
        var rightToLeft = false
        /// Spreads start one page later (Mihon's "shift").
        var shiftSpreads = false
        /// Off: the card between two loaded chapters shows only when chapters are missing in between.
        var alwaysShowTransition = true
        /// Tall pages become slices at most `ImageLoader.maxPixelLength` long (webtoon mode).
        var sliceTall = false
        /// Decode width in pixels for webtoon mode.
        var webtoonWidth: CGFloat = ImageLoader.maxPixelWidth
    }

    /// One page of a spread, in screen order.
    struct SpreadPage {
        let page: SourcePage
        let index: Int
    }

    /// One scroll target: a page (or half a page, or a spread), or the card shown before the first
    /// chapter and after each one.
    struct Item: Identifiable {
        enum Kind {
            /// The page, or the first page of a spread in reading order.
            case page(SourcePage, index: Int, count: Int)
            /// Before `chapter`: the chapter that comes before it, if any.
            case start(previous: ChapterRecord?)
            /// After `chapter`: the chapter that comes next, if any.
            case end(next: ChapterRecord?)
        }

        let id: String
        let chapter: ChapterRecord
        let kind: Kind
        /// Which half of a split wide page this item shows.
        var half: ImageTransform.Half? = nil
        /// Which slice of a tall page this item shows, top to bottom.
        var slice: Int? = nil
        /// Both pages of a two-page spread, left to right on screen; empty for a single page.
        var spread: [SpreadPage] = []
        /// The page ids this item shows, so a page can be found again after pages are re-paired.
        var pageIDs: [String] = []
    }

    let sourceId: String
    let manga: LibraryManga
    @Published private(set) var sections: [Section] = [] { didSet { rebuildItems() } }
    @Published private(set) var items: [Item] = []
    @Published private(set) var error: Error?
    @Published private(set) var isLoadingNext = false
    @Published private(set) var currentChapter: ChapterRecord
    @Published private(set) var currentPage = 0
    /// The item at the top (webtoon) or on screen (paged). Bound to the scroll view.
    @Published var position: String?
    /// False while a chapter loads and the scroll view moves to its starting page.
    @Published private(set) var ready = false
    var layout = Layout() { didSet { if layout != oldValue { rebuildItems() } } }
    /// Applied to prefetched pages (crop, colours), so they are ready when shown.
    var transform = ImageTransform.plain
    /// Set when the reader opens; the next and previous chapters skip their chapters.
    var excludedScanlators: Set<String> = [] { didSet { navigator = makeNavigator() } }
    private let rules: SkipRules
    private let display: ChapterDisplay
    private var navigator: ChapterNavigator!
    /// Sizes of pages decoded so far, by page id.
    private var pageSizes: [String: CGSize] = [:]
    /// Bumped by each `open` and by `close`, so a chapter still loading for the one before is dropped.
    private var generation = 0
    private var closed = false

    init(sourceId: String, manga: LibraryManga, start: ChapterRecord, rules: SkipRules = .current(), display: ChapterDisplay? = nil) {
        self.sourceId = sourceId
        self.manga = manga
        self.rules = rules
        self.display = display ?? ChapterDisplay.load(for: manga.key)
        currentChapter = start
        navigator = makeNavigator()
    }

    private func makeNavigator() -> ChapterNavigator {
        ChapterNavigator(chapters: manga.chapters, display: display, excludedScanlators: excludedScanlators, rules: rules)
    }

    var currentSection: Section? { sections.first { $0.id == currentChapter.url } }

    static func pageID(_ chapterURL: String, _ index: Int) -> String { "\(chapterURL)#\(index)" }

    /// The next chapter to read, by the chapter list's order and the skip rules.
    func chapter(after chapter: ChapterRecord) -> ChapterRecord? { navigator.next(after: chapter) }

    func chapter(before chapter: ChapterRecord) -> ChapterRecord? { navigator.previous(before: chapter) }

    /// Shows only `chapter`, replacing what was loaded, at `page` (its saved page when nil). The time
    /// read so far goes to the chapter before; the clock starts again once `chapter` is ready.
    func open(_ chapter: ChapterRecord, page: Int? = nil, provider: PageProvider, repo: LibraryRepository, now: Date = Date()) async {
        guard !closed else { return }
        stopClock(repo: repo, now: now)
        generation += 1
        let generation = generation
        isLoadingNext = false
        ready = false
        error = nil
        sections = []
        position = nil
        currentChapter = chapter
        currentPage = 0
        do {
            let loaded = try await provider.pages(for: chapter)
            guard generation == self.generation else { return }
            let pages = loaded.map(\.sourcePage)
            sections = [Section(chapter: chapter, pages: pages)]
            if case .local? = loaded.first { provider.downloads.readerOpened(chapter) }
            let start = page ?? (chapter.read ? 0 : chapter.lastPageRead)
            let index = min(max(start, 0), max(pages.count - 1, 0))
            currentPage = index
            // The scroll view only moves to an item it has laid out.
            try? await Task.sleep(nanoseconds: 60_000_000)
            position = itemID(containing: Self.pageID(chapter.url, index))
            try? await Task.sleep(nanoseconds: 60_000_000)
        } catch {
            guard generation == self.generation else { return }
            self.error = error
        }
        guard generation == self.generation else { return }
        ready = true
        guard error == nil else { return }
        windowState = nil
        updatePreloads(provider: provider, from: PreloadWindow.Entry(chapterURL: chapter.url, index: currentPage))
        // The view starts the clock and the history when it sees `ready` without an error, so a next
        // chapter that fails at once has to fail after that.
        try? await Task.sleep(nanoseconds: 60_000_000)
        guard generation == self.generation, let section = currentSection else { return }
        loadNextIfNear(section.chapter, page: currentPage, count: section.pages.count, provider: provider)
    }

    /// The reader was dismissed: a chapter still loading is dropped, and its preloads and page window go.
    func close() {
        guard !closed else { return }
        closed = true
        generation += 1
        isLoadingNext = false
        windowProvider = nil
        Self.releaseWindow(owner: windowOwner, after: preloadTask)
    }

    /// Moves a new scroll view (after a reading mode change) to the item the old one showed.
    func reposition() async {
        guard ready, let target = position else { return }
        ready = false
        position = nil
        try? await Task.sleep(nanoseconds: 60_000_000)
        position = target
        try? await Task.sleep(nanoseconds: 60_000_000)
        ready = true
    }

    /// Scrolls to `page` of the current chapter.
    func jump(to page: Int) {
        guard let section = currentSection, section.pages.indices.contains(page) else { return }
        position = itemID(containing: Self.pageID(section.id, page))
    }

    /// The item `offset` places from the current one, for tap zones and keys.
    func item(offset: Int) -> String? {
        guard let position, let index = items.firstIndex(where: { $0.id == position }) else { return nil }
        let target = index + offset
        return items.indices.contains(target) ? items[target].id : nil
    }

    /// The item showing the page `pageID`: its own item, or the spread it is part of.
    func itemID(containing pageID: String) -> String? {
        items.first { $0.id == pageID || $0.pageIDs.contains(pageID) }?.id
    }

    /// A page's size became known (decoded on screen or prefetched). Only a page turning out wide
    /// (while wide pages split or spreads are paired) or tall (while tall pages are sliced) changes the items.
    func learnSize(_ size: CGSize, of pageID: String) {
        let old = pageSizes[pageID]
        pageSizes[pageID] = size
        // A page is decoded ahead only once its size is known.
        if size != old, let windowProvider, let windowPosition { updatePreloads(provider: windowProvider, from: windowPosition) }
        let wideChanged = PageGeometry.isWide(size) != (old.map(PageGeometry.isWide) ?? false)
        let width = layout.webtoonWidth
        let slicesChanged = PageGeometry.sliceCount(size, maxPixelWidth: width) != (old.map { PageGeometry.sliceCount($0, maxPixelWidth: width) } ?? 1)
        guard (wideChanged && (layout.splitWide || layout.dualPage)) || (slicesChanged && layout.sliceTall) else { return }
        rebuildItems()
    }

    /// Records progress for the item now on screen and loads what comes next.
    func positionChanged(repo: LibraryRepository, provider: PageProvider) {
        guard ready, let position, let index = items.firstIndex(where: { $0.id == position }) else { return }
        let item = items[index]
        switch item.kind {
        case .page(_, let first, let count):
            // A spread counts as read up to its later page.
            let page = item.spread.map(\.index).max() ?? first
            currentChapter = item.chapter
            currentPage = page
            let wasRead = item.chapter.read
            let took = ContinuousClock().measure { repo.saveProgress(item.chapter, page: page, pageCount: count) }
            PerfLog.shared.log("write", "saveProgress \(PerfLog.ms(took)) ms \(item.chapter.name) p\(page + 1)")
            if !wasRead, item.chapter.read { provider.downloads.readerFinished(item.chapter) }
            updatePreloads(provider: provider, from: PreloadWindow.Entry(chapterURL: item.chapter.url, index: page))
            loadNextIfNear(item.chapter, page: page, count: count, provider: provider)
        case .end:
            if let count = sections.first(where: { $0.id == item.chapter.url })?.pages.count, count > 0 {
                let wasRead = item.chapter.read
                let took = ContinuousClock().measure { repo.saveProgress(item.chapter, page: count - 1, pageCount: count) }
                PerfLog.shared.log("write", "saveProgress \(PerfLog.ms(took)) ms \(item.chapter.name) p\(count)")
                if !wasRead, item.chapter.read { provider.downloads.readerFinished(item.chapter) }
            }
            if let section = sections.first(where: { $0.id == item.chapter.url }) {
                updatePreloads(provider: provider, from: PreloadWindow.Entry(chapterURL: section.id, index: max(section.pages.count - 1, 0)))
            }
            loadNext(after: item.chapter, provider: provider)
        case .start:
            break
        }
    }


    // MARK: Reading time

    /// When the clock started and which chapter it counts for, nil while paused. Time is credited to
    /// the chapter the clock started on, so a chapter change flushes it first.
    private var clockSince: Date?
    private var clockChapter: ChapterRecord?
    /// A reader left open (screen kept on) must not count for hours.
    private static let longestStretch: TimeInterval = 30 * 60

    func startClock(now: Date = Date()) {
        guard ready, error == nil, clockSince == nil else { return }
        clockSince = now
        clockChapter = currentChapter
    }

    /// Saves the whole seconds read since the clock started (to history, unless incognito) and pauses it.
    func stopClock(repo: LibraryRepository, now: Date = Date()) {
        guard let since = clockSince, let chapter = clockChapter else { return }
        clockSince = nil
        clockChapter = nil
        let seconds = min(now.timeIntervalSince(since), Self.longestStretch)
        if seconds >= 1 { repo.addReadingTime(Int(seconds), to: chapter) }
    }

    /// The reader moved to another chapter: credit the old one and start counting the new one.
    func restartClock(repo: LibraryRepository, now: Date = Date()) {
        stopClock(repo: repo, now: now)
        startClock(now: now)
    }

    func retryNext(provider: PageProvider) {
        guard let last = sections.last else { return }
        error = nil
        loadNext(after: last.chapter, provider: provider)
    }

    /// Mihon starts on the next chapter a few pages before the end, so it is there when reached;
    /// with a big window that is earlier, so the window can continue into it.
    private func loadNextIfNear(_ chapter: ChapterRecord, page: Int, count: Int, provider: PageProvider) {
        if count - page <= max(3, preloadSize(provider: provider)) { loadNext(after: chapter, provider: provider) }
    }

    private func loadNext(after chapter: ChapterRecord, provider: PageProvider) {
        guard !closed, chapter.url == sections.last?.id, !isLoadingNext, error == nil, let next = self.chapter(after: chapter) else { return }
        isLoadingNext = true
        let generation = generation
        // Weak, so a slow source does not keep a closed reader alive.
        Task { [weak self] in
            do {
                let pages = try await provider.pages(for: next).map(\.sourcePage)
                guard let self, generation == self.generation else { return }
                isLoadingNext = false
                if !sections.contains(where: { $0.id == next.url }) {
                    sections.append(Section(chapter: next, pages: pages))
                    if let windowPosition { updatePreloads(provider: provider, from: windowPosition) }
                }
            } catch {
                guard let self, generation == self.generation else { return }
                isLoadingNext = false
                self.error = error
            }
        }
    }

    // MARK: Preloading

    /// Names this reader's page window in `ImageLoader`, so another reader's window is not cleared by it.
    private let windowOwner = UUID()
    /// The latest window update; each one waits for the one before, so they apply in the order the user moved.
    private var preloadTask: Task<Void, Never>?
    /// The page the window was last set around: the last page of a chapter while its end card shows.
    private(set) var windowPosition: PreloadWindow.Entry?
    /// The provider of the last window update, for updates that no move asks for.
    private var windowProvider: PageProvider?
    /// What the last window update asked for; the same again (another slice of one page) is not repeated.
    private(set) var windowState: WindowState?

    struct WindowState: Equatable {
        let urls: [String]
        let plan: [PreloadWindow.Step]
        let transform: ImageTransform
        let width: CGFloat
        let sliced: Bool
    }

    /// Pages to keep ready ahead: "Pages to preload", or 1 on cellular with "Preload only on Wi-Fi".
    private func preloadSize(provider: PageProvider) -> Int {
        PreloadWindow.size(
            setting: Pref.readerPreloadPages.value(),
            heldBack: Pref.readerPreloadOnlyOnWiFi.value() && provider.downloads.isOnExpensiveNetwork
        )
    }

    /// Keeps the pages after `current` downloaded, nearest first, and drops what the reader has passed. The
    /// nearest pages are decoded as they will be shown while they fit the budget, the rest only downloaded.
    private func updatePreloads(provider: PageProvider, from current: PreloadWindow.Entry) {
        guard ready, !closed else { return }
        windowPosition = current
        windowProvider = provider
        let window = PreloadWindow(chapters: sections.map { ($0.id, $0.pages.count) }, current: current, ahead: preloadSize(provider: provider))
        let byChapter = Dictionary(sections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func pageAt(_ entry: PreloadWindow.Entry) -> SourcePage? {
            byChapter[entry.chapterURL].flatMap { $0.pages.indices.contains(entry.index) ? $0.pages[entry.index] : nil }
        }
        let urls = window.kept.compactMap { pageAt($0)?.url }
        let transform = transform
        let width = layout.webtoonWidth
        let sliced = layout.sliceTall
        let slice: Int? = sliced ? 0 : nil
        func decodedBytes(_ entry: PreloadWindow.Entry) -> Int? {
            guard let page = pageAt(entry),
                  let size = pageSizes[Self.pageID(entry.chapterURL, entry.index)] ?? ImageMemoryCache.shared.size(of: page.url) else { return nil }
            return PreloadWindow.decodedBytes(size, maxPixelWidth: sliced ? width : ImageLoader.maxPixelWidth, sliced: sliced)
        }
        let plan = window.plan(decodedBytes: decodedBytes)
        let state = WindowState(urls: urls, plan: plan, transform: transform, width: width, sliced: sliced)
        guard state != windowState else { return }
        windowState = state
        let owner = windowOwner
        var jobs: [(key: String, job: @Sendable () async -> Void)] = []
        for step in plan {
            let next = step.entry
            guard let page = pageAt(next), let section = byChapter[next.chapterURL] else { continue }
            let id = Self.pageID(next.chapterURL, next.index)
            let label = "\(section.chapter.name) p\(next.index + 1)"
            switch step.action {
            case .decode:
                let logLabel = (slice.map { "\(label) s\($0)" } ?? label) + " prefetch"
                let key = slice.map { ImageLoader.sliceKey(page.url, $0, maxPixelWidth: width, transform: transform) }
                    ?? ImageLoader.cacheKey(page.url, maxPixelWidth: ImageLoader.maxPixelWidth, transform: transform)
                jobs.append((key: key, job: { [weak self] in
                    // The page may have been passed just as the job started.
                    guard await ImageLoader.shared.isInWindow(page.url, owner: owner) else { return }
                    let loaded: Bool
                    if let slice {
                        loaded = (try? await ImageLoader.shared.slice(slice, of: page.url, headers: page.headers, maxPixelWidth: width, transform: transform, priority: .utility, label: logLabel)) != nil
                    } else {
                        loaded = (try? await ImageLoader.shared.image(page.url, headers: page.headers, transform: transform, priority: .utility, forReader: true, label: logLabel)) != nil
                    }
                    guard loaded, let size = ImageMemoryCache.shared.size(of: page.url) else { return }
                    await self?.learnSize(size, of: id)
                }))
            case .download:
                jobs.append((key: "preload " + page.url, job: { [weak self] in
                    guard await ImageLoader.shared.isInWindow(page.url, owner: owner) else { return }
                    guard let size = try? await ImageLoader.shared.preload(page.url, headers: page.headers, label: label + " preload") else { return }
                    await self?.learnSize(size, of: id)
                }))
            }
        }
        let previous = preloadTask
        previous?.cancel()
        preloadTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            // First, or jobs of passed pages would start in the places of the downloads stopped next.
            await PrefetchLimiter.shared.cancelAll(owner: owner)
            await ImageLoader.shared.setPageWindow(urls, owner: owner)
            // Superseded while the window was being set (the newer update sets its own jobs), or closed.
            guard !Task.isCancelled else { return }
            await PrefetchLimiter.shared.replaceWaiting(with: jobs, owner: owner)
        }
    }

    /// Drops the reader's waiting preloads and its page window, once its last update is over so that
    /// cannot set them again. Another reader's are left alone.
    private nonisolated static func releaseWindow(owner: UUID, after update: Task<Void, Never>?) {
        update?.cancel()
        Task {
            await update?.value
            await PrefetchLimiter.shared.cancelAll(owner: owner)
            await ImageLoader.shared.clearPageWindow(owner: owner)
        }
    }

    /// For a reader that went away without `close`.
    deinit { Self.releaseWindow(owner: windowOwner, after: preloadTask) }

    private func rebuildItems() {
        items = buildItems()
        // A page that joined or left a spread (or a half that is whole again) now has another item: follow it.
        if let position, !items.contains(where: { $0.id == position }) {
            var page = position.replacingOccurrences(of: Self.secondHalfSuffix, with: "")
            if let slice = page.range(of: Self.sliceSuffix) { page = String(page[..<slice.lowerBound]) }
            if let owner = itemID(containing: page) { self.position = owner }
        }
    }

    private static let secondHalfSuffix = "\nsecond"
    private static let sliceSuffix = "\nslice"

    private func buildItems() -> [Item] {
        guard let first = sections.first else { return [] }
        var items = [Item(id: "start\n" + first.id, chapter: first.chapter, kind: .start(previous: chapter(before: first.chapter)))]
        for (number, section) in sections.enumerated() {
            items += pageItems(section)
            let next = chapter(after: section.chapter)
            let endID = "end\n" + section.id
            let isLast = number == sections.count - 1
            // Kept while on screen, so the scroll view never loses the item it shows.
            if layout.alwaysShowTransition || isLast || position == endID || Self.hasGap(from: section.chapter, to: next) {
                items.append(Item(id: endID, chapter: section.chapter, kind: .end(next: next)))
            }
        }
        return items
    }

    /// Chapters are missing between `chapter` and `next` (Mihon shows the card for these).
    private static func hasGap(from chapter: ChapterRecord, to next: ChapterRecord?) -> Bool {
        guard let next, chapter.number >= 0, next.number >= 0 else { return false }
        return abs(next.number.rounded(.down) - chapter.number.rounded(.down)) > 1
    }

    private func pageItems(_ section: Section) -> [Item] {
        let count = section.pages.count
        let ids = (0..<count).map { Self.pageID(section.id, $0) }
        func single(_ index: Int, half: ImageTransform.Half? = nil) -> Item {
            Item(
                id: half == .second ? ids[index] + Self.secondHalfSuffix : ids[index],
                chapter: section.chapter,
                kind: .page(section.pages[index], index: index, count: count),
                half: half,
                pageIDs: half == .second ? [] : [ids[index]]
            )
        }
        if layout.dualPage {
            var sizes: [Int: CGSize] = [:]
            for (index, id) in ids.enumerated() { sizes[index] = pageSizes[id] }
            return PagePairing.pairs(pages: count, sizes: sizes, rtl: layout.rightToLeft, firstAlone: layout.shiftSpreads).map { group -> Item in
                guard group.count > 1 else { return single(group[0]) }
                let first = group.min() ?? group[0]
                return Item(
                    id: ids[first],
                    chapter: section.chapter,
                    kind: .page(section.pages[first], index: first, count: count),
                    spread: group.map { SpreadPage(page: section.pages[$0], index: $0) },
                    pageIDs: group.map { ids[$0] }
                )
            }
        }
        var items: [Item] = []
        for index in 0..<count {
            let size = pageSizes[ids[index]]
            if layout.splitWide, let size, PageGeometry.isWide(size) {
                items.append(single(index, half: .first))
                items.append(single(index, half: .second))
            } else if layout.sliceTall {
                // Like the halves: the first slice keeps the page's id and stands for the page.
                // A page not measured yet is one slice, so it is loaded as a slice from the start.
                let count = size.map { PageGeometry.sliceCount($0, maxPixelWidth: layout.webtoonWidth) } ?? 1
                for slice in 0..<count {
                    var item = single(index)
                    if slice > 0 {
                        item = Item(id: ids[index] + Self.sliceSuffix + "\(slice)", chapter: section.chapter, kind: item.kind)
                    }
                    item.slice = slice
                    items.append(item)
                }
            } else {
                items.append(single(index))
            }
        }
        return items
    }
}
