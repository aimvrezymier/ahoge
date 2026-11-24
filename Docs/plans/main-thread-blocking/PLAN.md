# Plan: main-thread-blocking

Fixes #14 items 4 and 5 in 5 tickets. Ticket 01 adds the PerfLog timing lines on unchanged code, so the "before" session can be recorded on the phone. Tickets 02 and 03 move source builds off the caller's thread: `JSHost.make` evaluates on the host's own queue, `queue.sync` leaves `JSHost`, `SourceManager.source(_:)` becomes async, concurrent requests share one build, and a source that times out is replaced on its next use. Tickets 04 and 05 move the launch load off the main thread: the database is opened and read in a detached task behind a themed loading screen, navigation is restored before the first screen, and background tasks wait for the load. Every ticket ends with an xtool release build in WSL; tests are written but not run, as Swift tests cannot run on this PC.

| # | Ticket | Slice (what works after it) | Blocked by | Type | Model |
|---|---|---|---|---|---|
| 01 | Log library load and source build timings | PerfLog records library load and source build durations and whether they ran on the main thread; "before" session recorded | none | logic | haiku |
| 02 | JSHost builds and evaluates off the caller's thread | `JSHost.make`/`ScriptSource.make` evaluate on the host queue; `source(_:)` async at every caller; no `queue.sync` in JSHost | 01 | logic | sonnet (JavaScriptCore concurrency) |
| 03 | Share one build per source and drop a source that timed out | Concurrent requests share one build; a timed-out source is replaced on its next use | 02 | logic | sonnet (in-flight Task sharing) |
| 04 | Library loads off the main thread, with a loading screen | `AppServices` `.loading` → `.loaded`/`.failed` off main; themed loading screen; navigation restored before the first screen; Retry off main | 01 | logic | sonnet (startup path) |
| 05 | Background tasks wait for the library load | Background update and backup wait for the load; `success: false` if it fails | 04 | logic | haiku |

## Requirement coverage
- 1 → 02 (async `source(_:)`, evaluation on the host queue), 03 (shared build)
- 2 → 02
- 3 → 02
- 4 → 03
- 5 → 04
- 6 → 04
- 7 → 04
- 8 → 04
- 9 → 05
- 10 → 01 (lines added), 02 and 04 (lines kept where the work moves)
- 11 → 01 (before session, user check), verify (after session)

## Order
01 → 02 → 03, and 01 → 04 → 05. The two chains share no files; they run one at a time.

## New dependencies
None.
