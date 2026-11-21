# Triage: reader-performance

2026-11-22. Webtoon mode, streamed chapters. Two symptoms: crashes after reading for a long time, and stutter while scrolling that only happens in the reader.

Static investigation only. No feedback loop exists yet: no Instruments (xtool builds on Windows), no simulator, and the app keeps no log from a session that crashed. Every hypothesis below is a prediction to test, not a finding. Labels: **Verified** means read in the code this session; **Inferred** means reasoned but not measured.

## Why there is no evidence today
- `AppLog.exportFile` (Advanced → share log) reads `OSLogStore(scope: .currentProcessIdentifier)` (AppLog.swift:11). After a crash the app is a new process, so the log of the session that crashed is gone. **Verified.**
- The app has no MetricKit subscriber, no memory footprint sampling and no hitch measurement (grep for `MetricKit`, `MXMetricManager`, `phys_footprint`, `os_proc_available_memory`: no hits). **Verified.**
- A memory kill (jetsam) leaves no crash report. It appears as a `JetsamEvent-*.ips` file in Settings › Privacy & Security › Analytics & Improvements › Analytics Data, while a real crash leaves an `Ahoge-*.ips` file. The list is only filled when "Share iPhone Analytics" is on. **Inferred** (the research note confirms or corrects this).

## Crash hypotheses (ranked)

### C1. Decodes on screen have no limit and never stop, and each one briefly costs twice the strip
- `ReaderPageView`'s `.task` calls `ImageLoader.slice`, which starts a `Task.detached` download and decode (ImageLoader.swift:131). Cancelling the view's task when it scrolls off does not cancel a detached task. **Verified.**
- Only prefetches go through `PrefetchLimiter` (limit 2). Loads started by views on screen have no limit. **Verified** (ReaderPageView.swift:97-101, ReaderModel.swift:292).
- `slices(_:)` decodes the whole strip with no length limit, then copies each slice into its own bitmap while the strip is still alive (ImageLoader.swift:233-255). The peak is about 2 × width × height × 4 B per page: an 800 × 30000 page is about 96 MiB of strip plus 96 MiB of slices. **Verified** mechanics; the size is arithmetic.
- None of this memory counts against the 96 MiB `NSCache` limit. **Verified.**
- Prediction: memory footprint spikes during fast scrolls or jumps through tall pages, and the kill is a `JetsamEvent`. Capping decodes on screen and cancelling decodes for pages that left the screen would remove the spikes.

### C2. The session keeps growing since chapters stopped being dropped
- 8eda87c (2026-11-21, reader-chapter-skip) removed `trimSections`. Sections are never removed now, so `items`, `pageSizes`, `PageAspect.known` and the lazy stack's views grow for the whole session. **Verified.** Issue #5 (the earlier memory kills) listed "nothing ever removes sections" as a cause, and the crashes came back after this change: the timing fits. **Inferred.**
- Per page this is small (strings, sizes, view state, with images dropped on `onDisappear`). Whether `LazyVStack` keeps the views of items it has passed is one question for the research note.
- Prediction: footprint rises steadily with chapters read even when nothing is decoding, and a session started fresh at chapter N lasts as long as one started at chapter 1.

### C3. A real crash, not a memory kill
- Nothing found in the code yet, but with no crash report it can't be ruled out.
- Prediction: an `Ahoge-*.ips` file with a stack trace, not a `JetsamEvent`.

## Stutter hypotheses (ranked)

### S1. Big slice bitmaps are copied for display on the main thread
- A full slice is up to the reader's width × 4096 px: about 13 MiB for an 800 px wide page, about 21 MiB at 1290 px. Each new slice hands Core Animation one large bitmap at once. **Inferred**: the main-thread copy cost is the research note's question B2.
- Prediction: hitches line up with slice appearances, not with network events. Shorter slices (for example 1024–2048 px) would spread the cost and cut the longest hitch.

### S2. Decodes competing for the CPU while scrolling
- Same mechanics as C1: every page flown past keeps downloading and decoding in full. **Verified** that the work exists; its effect on frame time is **Inferred**.
- Prediction: stutter is worse right after fast scrolls and jumps, and better with decodes capped and cancelled.

### S3. The image cache is too small, so decoded slices are decoded again
- At about 13–21 MiB a slice, 96 MiB holds about 4–7 slices. Prefetch runs 5 items ahead (ReaderModel.swift:191), and one tall page inserts all its slices at once (ImageLoader.swift:141-143). `NSCache` drops entries on its own terms. **Verified.**
- When a slice view misses the cache after the page's slicing task has finished, `slice()` downloads (from `URLCache`) and decodes the whole strip again (ImageLoader.swift:124-144). **Verified.**
- Prediction: a "decodes per page" counter reads above 1 for tall pages.

### S4. A synchronous database write on the main thread on every page change
- `saveProgress` runs a GRDB write (chapter, manga and history rows) on the `@MainActor` repository (LibraryRepository.swift:294-329). **Verified.**
- The database is a `DatabaseQueue` opened without a configuration (LibraryRepository.swift:51). GRDB uses WAL only for `DatabasePool` or when it is configured, so this database uses SQLite's default rollback journal, which syncs more per transaction. **Verified** (GRDB docs: DatabaseConnections.md, DatabaseSharing.md).
- `AppNavigator.readerMoved` also encodes and saves a JSON snapshot to UserDefaults on every page and chapter change (AppNavigator.swift:99-103). **Verified.**
- Prediction: timing `saveProgress` shows milliseconds per call, and the hitches line up with page changes.

### S5. Every page change redraws the whole reader, and the list it diffs keeps growing
- `position`, `currentPage` and `currentChapter` all publish (ReaderModel.swift:61-71, 178-186). `ReaderView` (683 lines, 28 `@AppStorage` values) re-runs its body, rebuilds `ForEach(model.items)` and works out `layout`, `pageTransform` and `zoomOptions` again for the visible items. **Verified.**
- `items` spans every chapter loaded this session (C2), and `positionChanged` and `item(offset:)` search it linearly. **Verified.**
- Prediction: the body's time grows with chapters read. Stutter gets worse late in a session, which matches "reading for a long time".

### S6. Learning a page's size rebuilds every item and inserts slices near the screen
- `learnSize` calls `rebuildItems()` for the whole item list when a page's slice count changes (ReaderModel.swift:167-175). A tall page goes from 1 item to n items when it is measured. **Verified.**
- Prediction: a hitch when a tall page's later slices appear, larger late in a session.

### S7. Smaller per-frame costs
- A `GeometryReader` preference reports the strip offset on every scroll frame (ReaderView.swift:339-351). **Verified**; cost **Inferred** to be small.
- A placeholder uses the 0.7 aspect guess until its slice loads, so its height changes (ReaderPageView.swift:155). **Verified.**

## Bug found on the way
- `cancelPrefetchesBehind` builds its keys with `cacheKey(… maxPixelWidth: 2048 …)` (ReaderModel.swift:281), but webtoon prefetches queue under `sliceKey(…, width, …)` (ReaderModel.swift:289). In webtoon mode the keys never match, so waiting prefetches of chapters behind are never dropped. **Verified.**

## What would turn these into evidence
One on-device session with:
1. Memory footprint sampled every few seconds, and at each memory warning.
2. Hitches: frames longer than twice the refresh interval, via `CADisplayLink`, each with what was going on (decodes running, items, chapters loaded).
3. How long `saveProgress` and `readerMoved` take.
4. Per page: decode count and time, cache hits and misses, decodes running at once.
5. MetricKit crash, hang and exit-reason payloads, and the log above, written to a file that survives a crash and is shared from Advanced.
