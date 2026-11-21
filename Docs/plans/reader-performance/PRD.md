# PRD: reader-performance (logging)

Status: approved (2026-11-22)

## Problem
In webtoon mode, with streamed chapters on an iPhone 15 Pro Max, the app crashes after reading for a long time, and scrolling stutters noticeably in the reader only. The code triage (TRIAGE.md) found 3 likely crash causes and 7 likely stutter causes, but none can be confirmed: there is no Instruments on this setup, and the shareable log loses everything from a session that crashed.

## Goal
One reading session on the phone, with logging on, produces a shareable log that shows memory, hitches, main-thread write times and page-loading behaviour up to a crash. That log is the evidence the reader fixes are chosen from.

## Users and stories
- As the reader of a long webtoon, I can turn on reader performance logging in Advanced, so that a session that stutters or crashes leaves a record.
- As the reader, after a crash I can share one file from Advanced that holds the crashed session, so that its cause can be diagnosed.

## Requirements
1. Advanced has a section "Reader performance logging" with a toggle, off by default. Its footer says it records memory, frame timing and page loading for sharing, costs a little performance while on, and keeps the last 5 sessions.
2. While the toggle is on, each app launch writes its entries to its own session file in Application Support. A crash or memory kill ends that file, and the next launch starts a new one.
3. At most 5 session files and 5 MB in total are kept; the oldest are deleted first.
4. Each entry reaches its session file within 1 s, written on a background queue, never on the main thread.
5. While the reader is open, every 5 s an entry records the app's memory footprint and `os_proc_available_memory`.
6. Each memory warning adds an entry.
7. Each frame longer than twice the expected frame time adds a hitch entry. Each entry records the decodes running, the item count and the chapters loaded.
8. Once a second while scrolling, an entry records the total hitch time in ms per second.
9. Each `saveProgress` and `readerMoved` call made by the reader adds its duration.
10. For each page, entries record how many times it was decoded, how long each decode took, its cache hits and misses, and how many decodes were running at once.
11. A MetricKit subscriber is always on, whatever the toggle says, and saves each crash, hang and exit-reason payload it receives.
12. Advanced's "Prepare logs → Share logs" produces one plain text file holding today's last 500 lines, then each saved session, then the MetricKit payloads as JSON.
13. No entry contains a page URL or a request header. A page is named by chapter name and page number.
14. No new dependency, and nothing is sent off the phone.
15. The reader behaves the same as before with the toggle on or off; only logging is added.

## Test seams
- The session log store (new), in `Ahoge/Services/`, tested in a temporary folder: writing, the 5-session and 5 MB limits, reading back after a simulated relaunch.
- The hitch maths (new): a pure function from frame timestamps to long frames and hitch ms/s.
- `AppLog.exportFile` (existing): the shared file includes the saved sessions and the MetricKit payloads.
- On the phone (the user): a session with the toggle on produces a shareable log; covers `CADisplayLink`, MetricKit delivery and the memory readings.

## Facts
- Verified (project.yml:4-5): iOS 17.0 deployment target, SwiftUI.
- Verified (memory note): builds go through xtool in WSL; Instruments is not available.
- Verified (AppLog.swift:11, AdvancedView.swift:49): the shareable log reads only the current process's OSLog entries.
- Verified (RESEARCH.md B4): an iOS app can't read its own OSLog from a previous launch; logs that must survive a crash have to be written to a file. MetricKit diagnostics arrive immediately on iOS 15+.
- Verified (RESEARCH.md B5): Apple's hitch thresholds are under 5 ms/s good, 5–10 investigate, 10+ act.
- Verified (UIKit-runloop-Ahoge-2026-11-02-001630.ips): iOS on-device hang detection produces reports for this xtool-signed build. The six existing reports are from the old SwiftData build's manga detail screen, not the reader.
- Verified (device report): iPhone 15 Pro Max (iPhone16,2), 7.48 GB, iOS 27.0.1.
- Verified (ImageLoader.swift:12): the decoded-image cache is an `NSCache` with a 96 MiB cost limit.
- Verified (ReaderPageView.swift:97-101, ImageLoader.swift:131): decodes started by views on screen run in `Task.detached`, have no limit, and keep running after the view leaves the screen.
- Verified (LibraryRepository.swift:294-329, :51; GRDB docs): `saveProgress` writes synchronously on the main actor to a `DatabaseQueue` that does not use WAL.
- Verified (git show 8eda87c): sections stay loaded for the whole session since reader-chapter-skip.
- Ranked hypotheses C1–C3 and S1–S7, with predictions: TRIAGE.md. Mihon and Apple practices: RESEARCH.md.

## Decisions
- Triage, then build the logging, then fixes chosen from one logged session (rejected: triage only; triage plus logging only).
- What is logged: memory, hitches with context, write timings, per-page decode and cache data, MetricKit payloads (rejected: judging by feel only, because it can't tell the suspects apart).
- MetricKit always on; detailed logging behind an Advanced toggle, off by default (rejected: always-on detailed logging; a third-party crash service).
- Keep the last 5 sessions, 5 MB total.
- A hitch is a frame longer than twice the expected frame time, plus a per-second ms/s total.
- The prefetch-cancel bug is left for the fix phase, so the first session measures the reader as it is now.
- One plain text file for sharing (rejected: a zip with one file per session).
- One session file per app launch.
- Memory sampled every 5 s while the reader is open, plus memory warnings.
- Entries name pages by chapter and page number, never by URL or header.
- Each entry is written within 1 s on a background queue.

## Out of scope
- Any fix to the reader; which fixes to make is decided in a later interrogate round, from the logged data.
- The webtoon prefetch-cancel key bug (ReaderModel.swift:281 vs :289).
- A third-party crash reporting service.
- Detailed logging that is always on.
- Any change to reader-chapter-skip.

## Open facts
- **Unknown:** whether MetricKit delivers payloads to an xtool-signed build. Resolved by the user's first logged session.
- **Unknown:** whether `JetsamEvent-*` reports exist after 2026-11-20. Resolved by the user (Analytics Data search), or by the logged session's memory entries and MetricKit exit counts.
- **Unknown:** whether `LazyVStack` keeps the state of rows it has passed. Resolved by the logged memory samples or by the fix-phase research.
