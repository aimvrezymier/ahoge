# Decisions: main-thread-blocking

## Request
"checkout our issus in github, and tell me if theyre fixed or not.. and then fix them and merge to main (locally) first then if its fixed, then push to github.."

Open work after the check: #14 item 4 (JS runtime can block the main thread) and item 5 (library loads synchronously on the main thread at launch).

## Settled
- Fact (Verified, Ahoge/Sources/SourceManager.swift:4,21): `SourceManager` is `@MainActor`; `source(_:)` is synchronous and builds `ScriptSource` → `JSHost` on a cache miss.
- Fact (Verified, JSHost.swift:66-83): `JSHost.init` evaluates the bootstrap and the whole source script inside `queue.sync`, so it runs on the caller's thread (the main thread).
- Fact (Verified, JSHost.swift:86-114): `evaluate`, `hasMethod` and `setSourceProperty` also use `queue.sync`. While a stuck call holds the serial queue, any of these called from the main thread blocks it until the script returns, possibly forever.
- Fact (Verified, JSHost.swift:119-135): `call` uses `queue.async`; the 30 s timeout resumes the caller but cannot stop the script, so the queue stays wedged and the cached source stays in `SourceManager.cache`.
- Fact (Verified, grep): 10 call sites of `SourceManager.source(_:)` (DownloadManager, PageProvider, GlobalSearch, SourceBrowseView x2, SourcePreferencesView x2, MangaDetailView, MigrateSheet, LibraryUpdater). `SourcePreferencesView.swift:17` reads `hasPreferences` (→ `hasMethod`) synchronously.
- Fact (Verified, LibraryRepository.swift:31-41, AppServices.swift:27-58, AhogeApp.swift:11-19): `AhogeApp.init` → `AppServices.init` → `LibraryRepository.open()` → `init` reads every library title with chapters, all categories and category links synchronously on the main actor before the first frame.
- Fact (Verified, BackgroundRefresh.swift:14-21,66-71): background tasks read `BackgroundRefresh.context`, set in `AppServices.make`; if it is nil the task completes with `success: false`.
- Fact (Verified, LibraryRepository.swift): views read the repository synchronously from its in-memory `loaded` dictionary, so lazy per-title loading would touch many call sites.
- Fact (Verified, Ahoge/Services/PerfLog.swift, AppDelegate.swift:10): a per-launch PerfLog file exists (Settings → reader perf logging) and already logs `app launch`.
- Fact (Verified, docs/agent/lessons.md): Swift tests cannot run locally; verification is an xtool build in WSL and an install to the phone over Wi-Fi.
- Fact (Inferred, JavaScriptCore public headers): the public API has no way to interrupt a running script; `JSContextGroupSetExecutionTimeLimit` is private API.
- Q1 Scope: fix #14 items 4 and 5 only (rejected: reopening items 1-3 or #12/#16)
- Q2 Building sources off the main thread: make `SourceManager.source(_:)` async so a cache miss builds the JSHost on its own queue (rejected: building every installed source at launch)
- Q3 Other sync JSHost calls: make `evaluate`, `hasMethod` and `setSourceProperty` async; work out `hasMethod` answers once when the source is built and keep them (rejected: leaving them on `queue.sync`)
- Q4 A source that times out: drop that source's cached instance so the next call builds a fresh one; the stuck script runs on until it ends (rejected: private `JSContextGroupSetExecutionTimeLimit`)
- Q5 Loading the library at launch: load the whole library off the main thread before the first screen, keep the in-memory model (rejected: lazy per-title chapter loading)
- Q6 Loading screen: plain themed screen; a small spinner only if the load takes over 0.5 s
- Q7 Background tasks during the load: wait for the load to finish instead of completing with success false (rejected: failing at once)
- Q8 Measurement: PerfLog lines for library load and each source build duration plus whether they ran on the main thread; logged on the current build and on the fixed build on the phone, then compared (rejected: by feel)
- Q9 Pushing: after the user accepts the fix, push local main to origin/main, including the 39 local-only commits
- Q10 Issues: close #12 and #16 now with a comment linking the fix commits; close #14 after the push
- Q11 Test seams: JSHost (JSHostTests: building a source does not block the caller; the other async calls work while a stuck call runs), SourceManager (SourceManagerTests: async build; a timed-out source is dropped and the next call gets a fresh one), AppServices with its `open` closure (AppServicesTests: starts loading, then loaded or failed; retry; waiting for the load). Tests written, not run locally; the xtool build and phone log are the evidence
- Q12 Out of scope: lazy per-title chapter loading; private JSC execution time limit; building every source at launch; #14 items 1-3; the `title-refresh` branch; reader-performance tickets 07-09
- Q13 PerfLog switch: the new lines use the existing reader perf logging switch (`Pref.readerPerfLogging`)
- Q14 A library that fails to open: keep the "Could not open the library" screen; Retry also loads off the main thread
- Q15 Restoring navigation: restore once the library has loaded, before the first screen shows (rejected: at startup as now)
- Q16 Background task when the load fails: the waiting task completes with `success: false`
- Q17 hasMethod and setSourceProperty: stay synchronous but never wait on the queue; `hasMethod` reads answers worked out at build time, `setSourceProperty` enqueues with `queue.async` and returns at once, so later calls on the serial queue see the new settings (rejected: making them async as first written in Q3)
- Plan breakdown approved: 5 tickets (01 logging, 02 JSHost, 03 SourceManager, 04 library load, 05 background tasks)
- Q18 Final review findings: fix both medium findings (prefs applied inside the build; build timeout) as ticket 06 before phone testing (rejected: accepting them). The low finding (unused `LibraryRepository.open()`) was not included

## Open
