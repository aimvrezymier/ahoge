# 01 — Keep a set number of pages ready ahead of the reader

- **Status:** done
- **Blocked by:** none
- **Change type:** logic
- **Model:** sonnet  <!-- concurrency in an actor, and memory limits that caused a kill before -->

## Goal
The reader always has the next N pages downloaded, nearest first, and loads one more each time the user moves on. N is "Pages to preload" in Reader settings, 3 to 10, 5 by default.

## Files
- create: `Ahoge/Features/Reader/PreloadWindow.swift`
- create: `Tests/AhogeTests/PreloadWindowTests.swift`
- modify: `Ahoge/Features/Reader/ReaderModel.swift`
- modify: `Ahoge/Services/PrefetchLimiter.swift`
- modify: `Ahoge/Services/ImageLoader.swift`
- modify: `Ahoge/App/Preferences.swift`, `Ahoge/Backup/BackupPreferences.swift`
- modify: `Ahoge/Features/Reader/ReaderSettings.swift`, `Ahoge/Features/More/SettingsSearch.swift`
- modify: `Tests/AhogeTests/PrefetchLimiterTests.swift`, `Tests/AhogeTests/ImageLoaderTests.swift`

## Interfaces
```swift
// Preferences.swift, beside readerPreloadOnlyOnWiFi
static let readerPreloadPages = Key("reader.preloadPages", 5)

// PreloadWindow.swift: pure, no loading
struct PreloadWindow {
    struct Entry: Equatable { let chapterURL: String; let index: Int }
    static let range = 3...10
    static let behind = 3
    /// Pages this close ahead are also decoded.
    static let decoded = 2

    /// Pages after the current one, nearest first, across loaded chapters.
    let ahead: [Entry]
    /// `ahead`, the current page and up to `behind` pages before it, across loaded chapters.
    let kept: [Entry]

    /// `chapters` is each loaded chapter's URL and page count, in reading order.
    init(chapters: [(url: String, pageCount: Int)], current: Entry, ahead count: Int)

    /// 1 when preloading is held back on cellular, else `setting` clamped to `range`.
    static func size(setting: Int, heldBack: Bool) -> Int
}

// PrefetchLimiter.swift
/// Replaces every waiting job with `jobs`, in order. Running jobs finish; a key already running is not added.
func replaceWaiting(with jobs: [(key: String, job: @Sendable () async -> Void)])

// ImageLoader.swift
/// The pages to keep. Pages that leave the window lose their bytes and their decoded copies.
func setPageWindow(_ urls: Set<String>, owner: UUID)
/// Empties the window, unless another reader has set it since.
func clearPageWindow(owner: UUID)
/// Downloads a page without decoding it and returns its size, recorded as `image` does.
func preload(_ url: String, headers: [String: String], label: String?) async throws -> CGSize?
```

## Steps
1. Write the failing tests listed under Tests.
2. `PreloadWindow`: an unknown chapter or an empty list gives empty arrays. A current index outside the chapter is clamped.
3. `PrefetchLimiter`: limit 3 in `shared`. Add `replaceWaiting`. Remove `enqueue` and `cancel(_:)` once nothing uses them, moving the existing tests to `replaceWaiting`. Keep `cancelAll` and the memory warning handling.
4. `ImageLoader`, downloaded bytes:
   - Fetch through one actor method that returns the stored bytes, joins a download of the same URL already running, or starts one. `image`, `slice` and `preload` all use it, so a page is never downloaded twice at the same time. It must still run off the main thread, and a visible page joining a preload must raise its priority by awaiting the task.
   - Store bytes only for http(s) URLs in the current window, and only while the store stays at or under 64 MiB. Covers and downloaded (file) pages are never stored.
   - After a download ends, check the window again before storing.
   - A memory warning empties the store.
5. `ImageLoader`, decoded copies: record the cache keys inserted for each page URL in the window (plain, transformed and slices). When a URL leaves the window, remove those keys from `ImageMemoryCache`. Keep `ImageMemoryCache.sizes`. A view on screen holds its own image, so this never blanks a page.
6. `ReaderModel`:
   - Add `updatePreloads(provider:)`: build the window from `sections`, `currentChapter` and `currentPage`, call `setPageWindow`, then `replaceWaiting`. The first `PreloadWindow.decoded` pages use the existing decode path (slice 0 in webtoon mode, as that caches every slice). The rest use `preload`. Both end in `learnSize`.
   - `setPageWindow` and `replaceWaiting` must be applied in the order the user moved. Cancel the previous update task, and check for cancellation between the two calls.
   - Call it at the end of `open` once `ready` is true and there was no error, in `positionChanged` for pages and for the end card (from the chapter's last page), and when `loadNext` has added a chapter.
   - `loadNext` starts when `count - page <= max(3, window size)`.
   - Remove `cancelPrefetchesBehind`, `prefetchesCancelled` and the old fixed 5 and 3 page prefetches.
   - `deinit` also clears this reader's window.
7. Setting: in Reader settings > Reading, above "Preload only on Wi-Fi", `Stepper("Pages to preload: \(n)", value:, in: PreloadWindow.range)`. Add to the footer: "More pages help on slow connections but use more data." Add it to `backupNames` and the settings search (keywords "preload", "ahead", "buffer").

## Tests
- `PreloadWindow`: nearest first; moving one page adds exactly one page; continues into the next chapter; keeps 3 behind, across a chapter start; clamps 1 to 3 and 99 to 10; held back gives 1.
- `PrefetchLimiter`: 3 at once; `replaceWaiting` drops passed jobs, keeps the new order and does not add a running key again.
- `ImageLoader`, using `URLProtocol` or the smallest seam needed to count requests: two callers at once make one download; a preloaded page decodes without a second download; a page leaving the window loses its bytes and decoded copies; another owner's window is not cleared.
- `ReaderModel` behaviour is covered by the window tests and the user's check. Existing reader tests must still compile.

## Done when
- [x] `wsl -d Ubuntu-24.04 -- bash /mnt/c/Users/keean/Desktop/QuackyDev/projects/ahoge/Scripts/test-on-phone.sh --compile` exits 0 (compiles the app and the tests)
- [x] `xtool dev build -c release` in WSL exits 0 with no new warnings in the changed files
- [x] `grep -nE "cancelPrefetchesBehind|prefetchesCancelled" Ahoge/Features/Reader/ReaderModel.swift` finds nothing

The tests are written, not run, until the push to GitHub (DECISIONS.md Q7).

## User checks
- Before installing: with "Reader performance logging" on, scroll fast through a chapter not opened before and share the log.
- After installing: do the same with another unopened chapter of the same series, with 5 pages.
- Compare how many visible pages had to download or join a running download, and the fetch time of those that did. Memory must not climb through the session.
- Change the setting to 3 and 10, and reopen the reader: the value stays.
- Scroll from one chapter into the next: the first pages are ready and the strip does not jump.

## Do not
- Add dependencies or new disk storage.
- Raise the 96 MiB decoded cache limit.
- Remove sections above the current one (it made the strip jump, see reader-chapter-skip).
- Change `ReaderPageView.swift` or the scroll views.
- Log page URLs or request headers.

## Context
Decisions: `Docs/plans/page-preload/DECISIONS.md`. Mihon's loading order: `Docs/plans/reader-performance/RESEARCH.md` A2. The earlier memory kill: `Docs/plans/reader-performance/DECISIONS.md`, "Fixes from the logged session".
