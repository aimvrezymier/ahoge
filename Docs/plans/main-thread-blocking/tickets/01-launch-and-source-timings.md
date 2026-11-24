# 01 — Log library load and source build timings

- **Status:** done
- **Blocked by:** none
- **Change type:** logic
- **Model:** haiku

## Goal
With reader perf logging on, the PerfLog file records how long the library load at launch takes and how long each source build takes, and whether each ran on the main thread. This build records the "before" session; tickets 02 and 04 keep the same lines.

## Files
- modify: `Ahoge/Library/LibraryRepository.swift`
- modify: `Ahoge/SourceRuntime/JS/JSHost.swift`
- modify: `Ahoge/Services/SourceManager.swift`
- modify: `Tests/AhogeTests/JSHostTests.swift`

## Interfaces
```swift
// Existing, used as is (Ahoge/Services/PerfLog.swift):
final class PerfLog {
    static let shared: PerfLog
    /// Appends "<time> [<category>] <message>". Does nothing when reader perf logging is off.
    func log(_ category: String, _ message: @autoclosure () -> String)
    /// Milliseconds with one decimal, e.g. "12.3".
    static func ms(_ duration: Duration) -> String
}

// New in JSHost (Ahoge/SourceRuntime/JS/JSHost.swift):
final class JSHost {
    /// How long evaluating the bootstrap and source script took, and whether it ran on the main thread.
    struct BuildTiming: Equatable {
        let duration: Duration
        let onMain: Bool
    }
    private(set) var buildTiming: BuildTiming   // set inside init
    // existing init kept: init(script: String, http: HTTPClient = HTTPClient(), log: @escaping (String) -> Void = { _ in }) throws
}
```

## Steps
1. Test first, in `Tests/AhogeTests/JSHostTests.swift`: add `func testBuildTimingIsRecorded() throws` that builds `try host("var source = {};")` and asserts `h.buildTiming.duration >= .zero`. (Tests are written, not run; see Context.)
2. In `JSHost`, add `struct BuildTiming` and `private(set) var buildTiming: BuildTiming`. In `init`, inside the existing `try queue.sync { ... }` block, take `let start = ContinuousClock.now` before `installNatives()` and, after `source = value`, set `buildTiming = BuildTiming(duration: ContinuousClock.now - start, onMain: Thread.isMainThread)`. Because `buildTiming` must be initialised before `queue.sync` captures `self`, first set `buildTiming = BuildTiming(duration: .zero, onMain: Thread.isMainThread)` next to `self.log = log`.
3. In `SourceManager.source(_:)`, right after `let source = try ScriptSource(...)`, add:
   `PerfLog.shared.log("source", "build \(id) \(PerfLog.ms(source.host.buildTiming.duration)) ms, main \(source.host.buildTiming.onMain)")`
4. In `LibraryRepository.init(db:)`, take `let start = ContinuousClock.now` as the first line. After the category-link loop (the last line of `init`), add:
   `PerfLog.shared.log("app", "library load \(PerfLog.ms(ContinuousClock.now - start)) ms, \(loaded.count) titles, \(loaded.values.reduce(0) { $0 + $1.chapters.count }) chapters, main \(Thread.isMainThread)")`

## Done when
- [x] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [x] New or changed tests are written but not run (see Context).
- [x] (run by the implementer) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- Install this build on the phone. In More → Advanced, turn on reader perf logging. Force-quit and open the app, then open 3 different sources in Browse (so each one is built). Share logs. The `[app] library load` line and the `[source] build` lines are the "before" figures; on this build every line should say `main true`.

## Do not
- Add dependencies.
- Touch files not listed above.
- Change what the library load or source build does; this ticket only measures.
- Log a URL, a request header or a title name (PerfLog rule).

## Context
- PRD requirement 10: "PerfLog records how long the library load takes and how long each source build takes, and whether each ran on the main thread. The lines are written only while the reader perf logging switch (`Pref.readerPerfLogging`) is on." `PerfLog.shared` already checks that switch, so no extra check is needed.
- PRD requirement 11: a session is recorded on the current build and on the fixed build. This ticket's build is the current behaviour plus logging.
- `LibraryRepository` is `@MainActor`; `loaded` is `private var loaded: [String: LibraryManga]` and `LibraryManga.chapters` is an array.
- Swift 5 language mode. Tests use XCTest with `@testable import Ahoge`. Swift tests cannot run on this PC (project lesson); xtool builds only the app target, so new tests compile only in CI and are not run here.
