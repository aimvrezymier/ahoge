# PRD: main-thread-blocking

Status: approved (2026-11-24)

## Problem
Two kinds of work in Ahoge can block the main thread (#14 items 4 and 5). Building a source evaluates its whole script on the main thread, as `SourceManager` is `@MainActor` and `JSHost.init` runs in `queue.sync`. A script stuck in a loop wedges that source's queue, and any later `queue.sync` call from the main thread waits on it. At launch, the whole library and every chapter are read synchronously on the main actor before the first frame, including background launches.

## Goal
Building a source and loading the library at launch no longer run on the main thread, and a stuck source no longer blocks the app or its own later calls.

## Users and stories
- As a reader, I can open a source, search or browse without the app freezing while the source's script loads, so that the interface stays responsive.
- As a reader, I can keep using other sources after one source's script gets stuck, and the stuck source works again on its next call.
- As a reader with a large library, I see the app's themed launch screen instead of a frozen app while the library loads.
- As a reader, background library updates and backups still run when iOS launches the app in the background.

## Requirements
1. `SourceManager.source(_:)` is `async`. On a cache miss, the `JSHost` bootstrap and source script are evaluated on the host's own queue, not on the calling thread. All 10 call sites await it. (Q2)
2. `JSHost.evaluate`, `hasMethod` and `setSourceProperty` are `async` and no longer use `queue.sync` from the caller. (Q3)
3. Whether the source defines each method `hasMethod` is asked about is worked out once when the source is built and kept, so `hasPreferences` reads no JavaScript afterwards. (Q3)
4. When a source call times out, `SourceManager` drops that source's cached instance. The next `source(_:)` call for that id builds a fresh `JSHost`. The stuck script is left to run until it ends. (Q4)
5. `AppServices` starts in a loading state and opens the library off the main thread. When the load ends it becomes `loaded` or `failed`, as today. (Q5)
6. While `AppServices` is loading, the app shows a plain screen in the app's theme. A small spinner appears on it only once the load has taken over 0.5 s. (Q6)
7. When the library fails to open, the "Could not open the library" screen is shown as today, and Retry also opens the library off the main thread. (Q14)
8. Navigation is restored once the library has loaded, before the first screen shows. (Q15)
9. A background update or backup task that starts while the library is loading waits for the load. It runs once the library is loaded, and completes with `success: false` if the load fails. (Q7, Q16)
10. PerfLog records how long the library load takes and how long each source build takes, and whether each ran on the main thread. The lines are written only while the reader perf logging switch (`Pref.readerPerfLogging`) is on. (Q8, Q13)
11. A PerfLog session is recorded on the phone on the current build and on the fixed build, and the two are compared. (Q8)

## Test seams
- `JSHost` (`Tests/AhogeTests/JSHostTests.swift`): building a source does not block the caller; the other async calls work while a stuck call runs.
- `SourceManager` (`Tests/AhogeTests/SourceManagerTests.swift`): the async build; a timed-out source is dropped and the next call gets a fresh one.
- `AppServices` with its `open` closure (`Tests/AhogeTests/AppServicesTests.swift`): starts loading, then becomes loaded or failed; Retry; waiting for the load.

Swift tests cannot run locally, so tests are written but not run. The evidence is an xtool build in WSL, an install to the phone over Wi-Fi and the PerfLog comparison. (Q11)

## Facts
- Verified (`SourceManager.swift:4,21`): `SourceManager` is `@MainActor`; `source(_:)` is synchronous and builds `ScriptSource` → `JSHost` on a cache miss.
- Verified (`JSHost.swift:66-83`): `JSHost.init` evaluates the bootstrap and the whole source script inside `queue.sync`, on the caller's thread.
- Verified (`JSHost.swift:86-114`): `evaluate`, `hasMethod` and `setSourceProperty` use `queue.sync`; while a stuck call holds the serial queue, calling any of them from the main thread blocks it until the script returns.
- Verified (`JSHost.swift:119-135`): `call` uses `queue.async`; the 30 s timeout resumes the caller but cannot stop the script, so the queue stays wedged and the cached source stays in `SourceManager.cache`.
- Verified (grep): 10 call sites of `SourceManager.source(_:)` (DownloadManager, PageProvider, GlobalSearch, SourceBrowseView x2, SourcePreferencesView x2, MangaDetailView, MigrateSheet, LibraryUpdater). `SourcePreferencesView.swift:17` reads `hasPreferences` synchronously.
- Verified (`LibraryRepository.swift:31-41`, `AppServices.swift:27-58`, `AhogeApp.swift:11-19`): `AhogeApp.init` → `AppServices.init` → `LibraryRepository.open()` → `init` reads every library title with chapters, all categories and category links synchronously on the main actor before the first frame.
- Verified (`BackgroundRefresh.swift:14-21,66-71`): background tasks read `BackgroundRefresh.context`, set in `AppServices.make`; if it is nil the task completes with `success: false`.
- Verified (`LibraryRepository.swift`): views read the repository synchronously from its in-memory `loaded` dictionary.
- Verified (`PerfLog.swift`, `AppDelegate.swift:10`): a per-launch PerfLog file exists and already logs `app launch`.
- Verified (`docs/agent/lessons.md`): Swift tests cannot run locally; verification is an xtool build in WSL and an install to the phone over Wi-Fi.
- Inferred (JavaScriptCore public headers): the public API has no way to interrupt a running script; `JSContextGroupSetExecutionTimeLimit` is private API.

## Decisions
- Fix #14 items 4 and 5 only (rejected: reopening items 1-3 or #12/#16). (Q1)
- Make `SourceManager.source(_:)` async (rejected: building every installed source at launch). (Q2)
- Make `evaluate`, `hasMethod` and `setSourceProperty` async and keep `hasMethod` answers from build time (rejected: leaving them on `queue.sync`). (Q3)
- Drop a timed-out source's cached instance (rejected: the private `JSContextGroupSetExecutionTimeLimit`). (Q4)
- Load the whole library off the main thread before the first screen and keep the in-memory model (rejected: lazy per-title chapter loading). (Q5)
- Background tasks wait for the load (rejected: failing at once). (Q7)
- Measure with PerfLog before and after (rejected: by feel). (Q8)
- Restore navigation after the load (rejected: at startup as now). (Q15)
- After the user accepts the fix, push local `main` to `origin/main`, including the 39 local-only commits; close #14 after the push. #12 and #16 were closed on 2026-11-24. (Q9, Q10)

## Out of scope
- Loading each title's chapters only when needed.
- Stopping a stuck script with the private JavaScriptCore execution time limit.
- Building every source at launch.
- #14 items 1-3 (already fixed).
- The unmerged `title-refresh` branch.
- `reader-performance` tickets 07-09.

## Open facts
- **Unknown:** how long the library load takes on the phone today — resolved by the "before" PerfLog session (requirement 11).
