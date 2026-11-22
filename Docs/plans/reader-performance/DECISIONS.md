# Decisions: reader-performance

## Request
i wanna investigate some performance issue while reading... do everything you can to investigate some proper best causes and best practices that applies on this app

## Settled
- Fact (Verified, project.yml:4-5): iOS 17.0 deployment target, SwiftUI. `onScrollGeometryChange` and other iOS 18 scroll APIs need an availability check.
- Fact (Verified, memory note + reader-scroll-stutter DECISIONS): builds go through xtool in WSL, so Instruments (macOS only) is not available.
- Fact (Verified, git log main): the scroll-stutter fix (single decode at screen width, 6666ff6 + 748d163) and the chapter-skip fix (8eda87c) are on main.
- Fact (Verified, ImageLoader.swift:12): decoded-image cache `NSCache` with a 96 MiB cost limit; cost = width × height × 4 bytes.
- Fact (Verified, ImageLoader.swift:57, 245): webtoon slices are at most 4096 px tall. At a 1179–1290 px wide screen (iPhone Pro sizes), a full slice costs about 19–21 MiB, so the cache holds about 4–5 full slices. (Inferred: prefetching 5 items ahead plus what is on screen can push prefetched slices out of the cache before they are shown.)
- Fact (Verified, PrefetchLimiter.swift:7): at most 2 prefetches run at once; the queue is first in, first out.
- Fact (Verified, ImageLoader.swift:233-255): slicing decodes the whole strip with no length limit, then copies each slice into its own bitmap. Runs off the main thread (`Task.detached`).
- Fact (Verified, ReaderPageView.swift:122-126): a page lets go of its image on `onDisappear`; scrolling back takes it from the cache or loads and decodes it again.
- Fact (Verified, ReaderPageView.swift:155, 8): a webtoon placeholder uses a remembered aspect, or a guess of 0.7, until its image loads.
- Fact (Verified, ReaderModel.swift:61-71, 178-197): `position` is published and bound to the scroll view, so every item that crosses the top of the screen publishes a change. `positionChanged` then sets `currentChapter` and `currentPage` (more publishes), saves progress and queues prefetches.
- Fact (Verified, LibraryRepository.swift:294-329, LibraryRepository is `@MainActor`): `saveProgress` runs a synchronous GRDB write (chapter, manga and history rows) on the main thread on every page change.
- Fact (Verified, AppNavigator.swift:99-103): `readerMoved` encodes and saves the navigation snapshot to UserDefaults on every page change and chapter change.
- Fact (Verified, ReaderView.swift:3-61): `ReaderView` observes the model and 28 `@AppStorage` values. Any published change re-runs its body, which rebuilds the `ForEach` over `model.items` and works out `layout`, `pageTransform` and `zoomOptions` again for every visible item.
- Fact (Verified, ReaderModel.swift:317-325, 167-175): `rebuildItems` rebuilds the whole item list for all loaded chapters (sections are never removed, per reader-chapter-skip), and runs whenever a page's size changes its slice count or wide state.
- Fact (Verified, ReaderView.swift:339-351): in webtoon mode a `GeometryReader` preference reports the strip offset on every scroll frame, for "Hide menu on scroll".
- Fact (Verified, ReaderModel.swift:155, 179): `item(offset:)` and `positionChanged` find the current item with a linear search over all items.

- Q1 Symptom: two problems. (1) Crashes are back after reading for a long time; it takes quite a while to crash. (2) Stutter while scrolling, very noticeable, only in the reader: the rest of the app is smooth. The chapter-skip after finishing a chapter is fixed. (rejected: paged lag, slow chapter open)
- Q2 Where: webtoon mode, streamed chapters. (iPhone model not given)
- Q3 Deliverable: a full code review / investigation / triage. Whether fixes follow in this feature is not settled (follow-up Q6).
- Q4 Evidence: user wants better logging and crash logging so problems can be handled systematically, plus the best code investigation possible now, using the mattpocock skills (diagnosing-bugs, research). (rejected: judging by feel only)
- Q5 Best-practice research: yes, including how Mihon handles reader performance.

- Fact (Verified, AppLog.swift:11, AdvancedView.swift:49): the shareable log reads only the current process's OSLog entries, so a session that crashed leaves no log.
- Fact (Verified, ReaderPageView.swift:97-101, ImageLoader.swift:131): decodes started by views on screen run in `Task.detached`, have no concurrency limit, and keep running after the view leaves the screen.
- Fact (Verified, ImageLoader.swift:233-255): slicing keeps the whole strip alive while it copies every slice, so the peak is about twice the strip's bitmap.
- Fact (Verified, git show 8eda87c): reader-chapter-skip removed `trimSections`; sections now stay for the whole session. Issue #5 named this as one cause of the earlier memory kills.
- Fact (Verified, LibraryRepository.swift:51 + GRDB docs DatabaseConnections.md): the library is a `DatabaseQueue` with no configuration, so it does not use WAL.
- Fact (Verified, ReaderModel.swift:281 vs 289): in webtoon mode `cancelPrefetchesBehind` uses different keys from the ones prefetches are queued under, so it never cancels anything.
- Triage with ranked hypotheses C1–C3 and S1–S7: TRIAGE.md.
- Research (Mihon + Apple guidance): RESEARCH.md (Mihon pinned at 1ed58f5). Key facts:
  - Fact (Verified, RESEARCH.md A1): Mihon's webtoon strip holds only the previous, current and next chapters and releases the others by reference count. This conflicts with reader-chapter-skip, which keeps every chapter to avoid the strip jumping; how to trim without the jump is an open design question for the fix stage.
  - Fact (Verified, RESEARCH.md A2): Mihon loads the current page first, then outwards, about 5 at once, and cancels work outside the nearest 2 chunks on every page change.
  - Fact (Verified, RESEARCH.md A3): Mihon decodes each page once into strips of about 4 MB, one strip decode at a time, with a 128 MB page cap; it frees bitmaps when a view is recycled and keeps the page's height.
  - Fact (Verified, RESEARCH.md B4): an app can't read its own OSLog from a previous launch on iOS; logs that must survive a crash have to be written to a file. MetricKit diagnostics arrive immediately on iOS 15+.
  - Fact (Verified, RESEARCH.md B5): Apple's hitch thresholds: under 5 ms/s good, 5–10 investigate, 10+ act.
  - Fact (Unknown, RESEARCH.md): whether MetricKit or on-device hang detection works on an xtool-signed build; whether `LazyVStack` keeps the state of rows it has passed.
  - Fact (Unknown): the availability of `onGeometryChange` (RESEARCH.md says to put it behind an iOS 18 check; not checked here). Look it up before using it.

- Q10 iPhone model: iPhone 15 Pro Max (report: iPhone16,2, 7.48 GB, iOS 27.0.1).
- Q9 Analytics Data, searched "ahoge": six `UIKit-runloop-Ahoge-*.ips` files dated 2026-11-02 to 2026-11-09; no `Ahoge-*` crash report. A JetsamEvent file is named by date, not app, so the search would not show it (follow-up Q11).
- Fact (Verified, UIKit-runloop-Ahoge-2026-11-02-001630.ips): this is a hang report (bug_type 328, "Completed Runloop Hang", 0.58 s), not a crash. Main thread in `MangaDetailView.refresh()` → `LibraryRepository.applyChapters` → SwiftData. That is the manga detail screen on the old SwiftData build (GRDB came in 56ddf17 on 2026-11-02), not the reader. Not evidence for the current reader problems.
- Fact (Verified, same report: `ht_enablement_prefix: HTThirdPartyDevSupport`): iOS's on-device hang detection does produce reports for this xtool-signed build. This settles one Unknown from RESEARCH.md.
- Fact (Verified, same report): memory pressure was already 67% on average during that session, with 2.6 GB available.

- Q6 Scope: triage (TRIAGE.md), then build the logging, then fixes chosen from one logged session on the user's phone. (rejected: triage only; triage + logging only)
- Q7 What the logging records: memory footprint every few seconds and on each memory warning; hitches (long frames via `CADisplayLink`) with what was going on at the time; `saveProgress` / `readerMoved` timings; per-page decode count, time, cache hits and misses, and decodes running at once; MetricKit crash, hang and exit-reason payloads. All written to a file that survives a crash and is shared from Advanced. No new dependency.
- Q8 When logging is on: MetricKit always; the detailed reader logging behind an Advanced toggle, off by default. No third-party crash service; nothing leaves the phone. (rejected: always on; third-party crash reporting)

- Q12 Log retention: the last 5 reading sessions in Application Support, 5 MB total, oldest deleted first. Share from Advanced bundles them with the MetricKit payloads in one file.
- Q13 Hitch definition: each frame longer than twice the expected frame time is logged; once a second while scrolling, the total hitch time in ms/s (Apple: under 5 good, 10+ needs fixing). Each entry records decodes running, item count and chapters loaded.
- Q14 Prefetch-cancel bug: left for the fix phase, so the first logged session measures the reader as it is now.
- Q15 Tests: CI unit tests for the log store (rotation, 5 MB cap, reading back after a relaunch) and the hitch maths; the user checks on the phone that a session with the toggle on produces a shareable log.
- Fact (Unknown, user to check): whether `JetsamEvent-*` files exist after 2026-11-20 (Q11). It doesn't block the logging work: MetricKit's exit counts and the memory samples answer the same question.
- Note: which fixes to make is decided after the logged session, in a further interrogate round on this feature.

- Test seams (spec round): (1) the session log store (new) in `Ahoge/Services/`, tested in a temporary folder; (2) the hitch maths (new), a pure function from frame timestamps to long frames and hitch ms/s; (3) `AppLog.exportFile` (existing), checked to include saved sessions and MetricKit payloads. `CADisplayLink`, MetricKit delivery and memory readings are covered by the user's on-phone check.
- Q16 Shared file: one plain text file from Advanced's existing "Prepare logs → Share logs": today's 500 lines, then each saved session, then MetricKit payloads as JSON. (rejected: a zip with one file per session)
- Q17 Toggle: a new Advanced section "Reader performance logging", off by default; its footer says it records memory, frame timing and page loading for sharing, costs a little performance while on, and keeps the last 5 sessions.
- Q18 Session: one app launch while the toggle is on, one file per launch; a crash or memory kill ends that file.
- Q19 Memory sampling: every 5 s while the reader is open, the app's memory footprint and `os_proc_available_memory`; plus an entry at each memory warning.
- Q20 Entry contents: pages are named by chapter name and page number; never page URLs or request headers.
- Q21 Kill survival: each entry is written to the file within 1 s, on a background queue; a kill loses at most the last second.
- Q22 Out of scope: any reader fix (decided later from the logged data), the prefetch-cancel bug, a third-party crash service, always-on detailed logging, any change to reader-chapter-skip. Nothing else excluded.

- Q23 MetricKit report retention (plan round): keep the newest 20 reports in their own folder, oldest deleted first, apart from the session files. (rejected: counting them in the sessions' 5 MB)
- Q24 Cache hits (plan round): a hit or miss is logged when a page asks `ImageLoader`; a page view's first-frame read from the cache is not logged. Accepted, as misses are what show re-decoding.
- Plan: 5 tickets (01 log store, toggle and sharing; 02 MetricKit; 03 page-load logging; 04 hitch and memory monitor; 05 write timings), approved as a breakdown by the user on 2026-11-22. No new dependencies.
- Fact (Verified, project.yml:66-71, Package.swift:24): the app target takes every file under `Ahoge/`, and the test target every file under `Tests/AhogeTests/`, so new files need no project edits.
- Fact (Verified, .github/workflows/ios.yml:24-70): the CI `test` job runs `xcodebuild test` on a simulator; it can be started by hand with `gh workflow run ios.yml --ref <branch>`. Tests can't run on this Windows machine.

- Q25 Backup exclusion (plan gate): the PerfLogs and MetricKit folders are excluded from backups, as written in tickets 01 and 02. The user approved the plan with this in it but did not answer Q25 separately.

- Q26 Where checks run (implement stage): everything stays local. No push and no CI; each ticket is built with `xtool dev build -c release` in WSL and installed on the phone over Wi-Fi when reachable. Consequence: the new unit tests (PerfLogTests, MetricKitRecorderTests, HitchMeterTests) are written but not run. (rejected: pushing the feature branch to run CI)

## Open
(none)

## Fixes from the logged session (2026-11-22)
Evidence: the session of 2026-11-21 19:01–20:19 ended in a memory kill (footprint 126 → 3368 MB, 8 MB left, about 4.3 MB per page read; two memory warnings emptied the image cache without lowering the footprint). Page turns cost about 34 ms plus about 0.09 ms per loaded item.
- Q27 Order: 06 late-load guard plus leak counts first (the memory kill is the urgent problem), then 07 the pager split (the fixed per-turn cost), then 08 the three-chapter window, then 09 screen-width decoding and tiling. (rejected: windowing before the pager split)
- Q28 Step 1 scope: the cancellation check before `image = loaded` plus counters; releasing on disappear already exists. (rejected: adding the release again)
- Q29 Window trimming: only when the strip is at rest, as `scrollPosition(id:)` already tracked by ID and still jumped mid-scroll (reader-chapter-skip 01). (rejected: ID re-anchoring alone)
- Q30 Where: tickets 06–09 in this feature, not a new one.
