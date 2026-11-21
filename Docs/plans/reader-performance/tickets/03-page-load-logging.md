# 03 — Page-load logging

- **Status:** todo
- **Blocked by:** 01
- **Change type:** logic
- **Model:** sonnet  <!-- changes inside the ImageLoader actor and its detached decode tasks -->

## Goal
With logging on, every reader page load logs a cache hit, a join of a running load, or a decode. Each decode entry has its count for that page, its fetch and decode times, and how many decodes were running. Pages are named by chapter and page number, never by URL. A thread-safe "decodes running" counter is added for ticket 04.

## Files
- modify: `Ahoge/Services/ImageLoader.swift`
- modify: `Ahoge/Features/Reader/ReaderPageView.swift`
- modify: `Ahoge/Features/Reader/ReaderView.swift`
- modify: `Ahoge/Features/Reader/ReaderModel.swift`

## Interfaces
```swift
// Ahoge/Services/ImageLoader.swift — new, above `actor ImageLoader`
/// Decodes running right now, readable from any thread (the reader's hitch entries).
final class DecodeCounter: @unchecked Sendable {
    var count: Int { get }   // lock-protected
    func begin()
    func end()
}

// In actor ImageLoader — new
nonisolated static let decodes = DecodeCounter()

// Changed signatures: one new trailing parameter each, defaulting to nil, so every existing caller
// and test compiles unchanged. `label` names the page in logs ("Ch. 12 p4 s1"); nil logs nothing.
func image(_ url: String, headers: [String: String] = [:], maxPixelWidth: CGFloat = ImageLoader.maxPixelWidth, transform: ImageTransform = .plain, priority: TaskPriority = .userInitiated, label: String? = nil) async throws -> UIImage
func slice(_ index: Int, of url: String, headers: [String: String] = [:], maxPixelWidth: CGFloat = ImageLoader.maxPixelWidth, transform: ImageTransform = .plain, priority: TaskPriority = .userInitiated, label: String? = nil) async throws -> UIImage

// Ahoge/Features/Reader/ReaderPageView.swift — new stored property and init parameter (last, defaulted)
/// Names the page in performance logs: "<chapter name> p<page number>"; empty logs nothing.
let label: String
// init(..., onSetCover: ((UIImage) -> Void)? = nil, label: String = "")

// Ahoge/Features/Reader/ReaderModel.swift — changed private helpers
private func prefetch(_ page: SourcePage, id: String, slice: Int? = nil, label: String)
private static func pages(of item: Item) -> [(page: SourcePage, id: String, index: Int)]

// Ticket 01 interface this depends on:
// PerfLog.shared.log(_ category: String, _ message: @autoclosure () -> String)
// PerfLog.ms(_ duration: Duration) -> String
```

## Steps
1. `DecodeCounter`: an `NSLock` around an `Int`. `begin()` adds 1, `end()` subtracts 1, `count` reads it.
2. `ImageLoader.image(...)`, when `label` is non-nil:
   - On the memory-cache hit at the top, log `PerfLog.shared.log("load", "hit \(label)")`.
   - When joining an `inFlight` task, log `"join \(label)"`.
   - The transform branch passes `label` on to its inner `image(...)` call.
   - Before creating the detached decode task: increment a per-page count in a new actor property `private var decodeCounts: [String: Int] = [:]`, keyed by `key` (never logged), and capture the count `n` and `label`.
   - Inside the detached task: call `Self.decodes.begin()` first and `defer { Self.decodes.end() }`. Time the fetch and the decode with `ContinuousClock` instants, since the values are needed afterwards: `let clock = ContinuousClock(); let t0 = clock.now; let data = try await Self.data(…); let t1 = clock.now; …decode and pixelSize…; let t2 = clock.now`, so fetch is `t1 - t0` and decode is `t2 - t1` (both `Duration`). After decoding, log `"decode \(label) #\(n) fetch \(PerfLog.ms(t1 - t0)) ms decode \(PerfLog.ms(t2 - t1)) ms running \(Self.decodes.count)"`. `running` includes this decode, as `end()` runs after the log line.
   - If the fetch or decode throws (including the existing `URLError(.cannotDecodeContentData)`), log `"decode failed \(label) #\(n)"` and rethrow the same error. `#n` counts attempts, failed ones included.
   - When `label` is nil, `begin()`/`end()` still run (the counter counts every decode), but nothing is logged.
   - The transform step (`transform.apply`) is not timed or logged. The inner plain `image(...)` call logs its own hit, join or decode. The second cache check and `inFlight` join after that inner call (ImageLoader.swift:97-98) stay silent.
   - `decodeCounts` is incremented for every decode, labelled or not, so `#n` stays right. For a transformed whole page the decode happens in the inner plain call, so it counts under the plain key. Transformed slices count under their own `pageKey`, which includes the transform. Both are fine: `#n` means "decodes of this cache key".
3. `ImageLoader.slice(...)` does the same: a hit on the slice cache key logs `"hit \(label)"`; joining a running `slicing` task logs `"join \(label)"`. Starting a slicing task increments the same `decodeCounts` dictionary, keyed by `pageKey`. `pageKey` equals `image`'s key for the same URL, width and transform, so `#n` counts every decode of that page, whole or sliced. It logs `"decode \(label) #\(n) fetch … ms decode … ms running …"` after `Self.slices(...)`, with decode time covering `Self.slices` and `pixelSize`, and `"decode failed \(label) #\(n)"` on a throw. The label is the one of the slice that started the decode (e.g. `… p4 s2`); later slices of the same page log `join` or `hit`. Wrap the detached task's body in `begin()`/`defer end()`.
Answers for steps 2 and 3:
- In `image`, `t2` is taken after the `recordSize` line (ImageLoader.swift:106-108), so "decode" covers `Self.decode`, `pixelSize` and `recordSize`. In `slice`, `t2` and the log line both come after the `pixelSize`/`recordSize` line (:135).
- Whole-page and slice decodes are counted separately when their widths differ: `cacheKey` adds `#w<width>` below 2048 px, so a page decoded whole (key = URL) and sliced at the webtoon width (key = URL#w1290) have separate counters. That is fine; `#n` means "decodes of this cache key". The sentence in step 3 about "whole or sliced" sharing a count only holds at the 2048 px width.
- `decodeCounts` may hold cache keys in memory: the rule is only that no URL or key is logged. It is never trimmed during a launch; one short string per page decoded is acceptable for this diagnostic.
- Joiners (`inFlight` or `slicing`) that get an error stay silent; only the task that decodes logs `decode failed`.
- In `slice`, `decodeCounts` is incremented only when a new `slicing` task is created, never when joining one.

4. `ReaderPageView`: add `let label: String` and the init parameter `label: String = ""`. In the existing `.task(id: "\(cacheKey)#\(attempt)")` (ReaderPageView.swift:91-109), pass `label: logLabel` to both loader calls, where `private var logLabel: String? { label.isEmpty ? nil : slice.map { "\(label) s\($0)" } ?? label }`.
5. `ReaderView.item(for:paged:)`: pass `label: "\(item.chapter.name) p\(index + 1)"` to `ReaderPageView`. `spread(_:)`: pass `label: "\(item.chapter.name) p\(side.index + 1)"`.
7. This ticket adds no test, so it needs no "fails before the change" evidence. The existing tests must still pass unchanged.
6. `ReaderModel`:
   - `pages(of:)` returns named tuples `(page: SourcePage, id: String, index: Int)`. The single-page branch returns `[(page: page, id: pageID(item.chapter.url, index), index: index)]`, using the `index` bound by `case .page(let page, let index, _)`; the spread branch maps `(page: $0.page, id: pageID(item.chapter.url, $0.index), index: $0.index)`.
   - In `positionChanged`, loop `for entry in Self.pages(of: next)` and call `prefetch(entry.page, id: entry.id, slice: next.slice, label: "\(next.chapter.name) p\(entry.index + 1)")`.
   - In `loadNext`, pass `label: "\(next.name) p\(index + 1)"`.
   - `prefetch` passes `label: (slice.map { "\(label) s\($0)" } ?? label) + " prefetch"` to both loader calls, so a prefetch line reads `… p4 s0 prefetch`.

## Process
- Branch `yaaw/reader-performance`, local only: nothing is pushed and CI is not used (user decision, 2026-11-22). The implementer only edits the files in Files, then stops and reports. The orchestrator commits the ticket as one commit `NN: <subject>`, builds it locally with xtool and installs it on the phone over Wi-Fi when the phone is reachable.
- There is no Swift toolchain on this machine. The "fails before the change" evidence is a short explanation of why the new tests can't pass without the change (a missing type, a wrong output). No red commit is pushed.
- The deployment target is iOS 17.0 (project.yml), so `Duration`, `ContinuousClock` and `MainActor.assumeIsolated` need no `@available` guard.
- Swift 5 language mode in both builds (project.yml `SWIFT_VERSION: "5.0"`, Package.swift `.swiftLanguageMode(.v5)`). Warnings are not errors and are not checked by Done when; avoid adding them. Tests use XCTest with `@testable import Ahoge`. New files under `Ahoge/` are picked up by XcodeGen (CI generates the project from project.yml) and by xtool (Package.swift has only the app target). New files under `Tests/AhogeTests/` are picked up by XcodeGen only: tests compile and run only in the iOS CI job. No project file is edited.

## Done when
- [ ] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [ ] New or changed tests are written but not run: xtool builds only the app target and CI is not used. Their correctness rests on review.
- [ ] (run by the implementer on the uncommitted working tree) `git diff -- Ahoge | grep -nE 'PerfLog\.shared\.log\(.*(url|headers|page\.url)'` prints nothing (no URL or header is logged).
- [ ] (run by the implementer before the commit) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- With logging on, read a few webtoon pages, then Share logs: the session has `[load] decode <chapter> pN sK #1 fetch … ms decode … ms running …` lines (with ` prefetch` at the end of the label for prefetches), and `hit` / `join` lines, with no `http` anywhere in the reader entries.

## Do not
- Add dependencies.
- Touch files not listed above.
- Change what is loaded, when, at what size or with what priority (R15: only logging is added).
- Fix the `cancelPrefetchesBehind` key mismatch (left for the fix phase, so this session measures the reader as it is now).
- Log a URL, a cache key or a request header.
- Log from `ReaderPageView.init` (it runs on every redraw of the reader).

## Context
PRD requirements this ticket delivers:
- R10. For each page, entries record how many times it was decoded, how long each decode took, its cache hits and misses, and how many decodes were running at once.
- R13. No entry contains a page URL or a request header. A page is named by chapter name and page number.
- R15. The reader behaves the same as before with the toggle on or off; only logging is added.

Decision Q24: a hit or miss is logged when a page asks `ImageLoader`. A page view's first-frame read straight from `ImageMemoryCache` (in `ReaderPageView.init`) is not logged.

Facts (Verified, read this session):
- `ImageLoader.image` checks `ImageMemoryCache.shared[key]`, then `inFlight[key]`, then starts `Task.detached` that calls `Self.data` and `Self.decode` (ImageLoader.swift:87-112).
- `ImageLoader.slice` checks the slice key, then `slicing[pageKey]`, then starts `Task.detached` that calls `Self.data` and `Self.slices` (ImageLoader.swift:122-147).
- `ReaderView.item(for:paged:)` builds `ReaderPageView` at ReaderView.swift:398-402 and `spread(_:)` at :427-432. `item.chapter` is a `ChapterRecord` with a `name`.
- `ReaderModel.prefetch` is at ReaderModel.swift:286-303; `pages(of:)` at :311-315; it is called in `positionChanged` (:192-194), and `loadNext` calls `prefetch` at :261-263.
- `PerfLog.shared.log` (ticket 01) does nothing and doesn't build the message when the switch is off.
