# 03 — Share one build per source and drop a source that timed out

- **Status:** done
- **Blocked by:** 02
- **Change type:** logic
- **Model:** sonnet  <!-- in-flight Task sharing on the main actor, with a race between build, reset and timeout -->

## Goal
Two requests for a source that is still being built wait for the same build, so a script is never evaluated twice at once. When a call to a source times out, `SourceManager` drops that instance, so the next `source(_:)` call builds a fresh `JSHost` and is not stuck behind the wedged queue.

## Files
- modify: `Ahoge/Services/SourceManager.swift`
- modify: `Ahoge/SourceRuntime/JS/ScriptSource.swift`
- modify: `Tests/AhogeTests/SourceManagerTests.swift`

## Interfaces
```swift
// Ahoge/SourceRuntime/JS/ScriptSource.swift (after ticket 02)
final class ScriptSource: MangaSource {
    let host: JSHost
    static func make(script: String, http: HTTPClient = HTTPClient()) async throws -> ScriptSource
    /// Called once each time a call ends with `SourceError.timeout`, before the error is thrown.
    var onTimeout: (() -> Void)?
}

// Ahoge/Services/SourceManager.swift
@MainActor
final class SourceManager: ObservableObject {
    private var cache: [String: (sha256: String, source: ScriptSource)]                      // existing
    private var building: [String: (sha256: String, task: Task<ScriptSource, Error>)] = [:]   // new
    func source(_ id: String) async throws -> any MangaSource                                   // async since 02
    /// Drops `source` from the cache if it is still the cached instance for `id`.
    func sourceTimedOut(_ id: String, _ source: ScriptSource)
    func resetSession(_ id: String)   // existing; also forgets a build in flight for `id`
    func resetSessions()              // existing; also forgets every build in flight
}

// Existing (Ahoge/SourceRuntime/JS/SourceError.swift): enum SourceError: LocalizedError, Equatable { case timeout(String), notInstalled(String), ... }
// Existing (Ahoge/SourceRuntime/MangaSource.swift): protocol MangaSource: AnyObject
```

## Steps
1. Tests first, in `Tests/AhogeTests/SourceManagerTests.swift`:
   - Move the store setup of the existing test (temporary directory, index JSON, `StubTransport`, `ExtensionStore`, `addRepo`, `install`) into `private func makeManager() async throws -> SourceManager`, and use it in the existing test.
   - Add `func testConcurrentRequestsShareOneBuild() async throws`: `let manager = try await makeManager()`; `async let a = manager.source("en.demo")`; `async let b = manager.source("en.demo")`; `let (x, y) = try await (a, b)`; `XCTAssertTrue(x === y)`.
   - Add `func testATimedOutSourceIsReplacedOnItsNextUse() async throws`: `let first = try await manager.source("en.demo")`; `manager.sourceTimedOut("en.demo", try XCTUnwrap(first as? ScriptSource))`; `let second = try await manager.source("en.demo")`; `XCTAssertFalse(second === first)`. Then `manager.sourceTimedOut("en.demo", try XCTUnwrap(first as? ScriptSource))` again (a stale instance) and assert `try await manager.source("en.demo") === second`.
2. In `ScriptSource`, add `var onTimeout: (() -> Void)?`. In `private func call<T>`, wrap `let data = try await host.call(method, arguments)` so that when it throws `SourceError.timeout`, `onTimeout?()` runs before the error is rethrown. Other errors are rethrown unchanged.
3. In `SourceManager.source(_:)`, after the cache check and before building:
   - If `building[id]` exists with the same `sha256` as `info.sha256`, `return try await` its `task.value`.
   - Otherwise read the script (`try extensions.scriptText(for: id)`) and seed the cookie jar as now, then create `let task = Task { try await ScriptSource.make(script: script, http: HTTPClient(jar: jar)) }` and store `building[id] = (info.sha256, task)`.
   - `do { let source = try await task.value ... } catch { if building[id]?.task == task { building[id] = nil }; throw error }`.
   - On success: if `building[id]?.task == task`, set `building[id] = nil`, then log the PerfLog `build` line (moved here from the old build line, same text), `source.applyPreferences(json: SourcePreferenceStore.json(for: id))`, set `source.onTimeout = { [weak self, weak source] in Task { @MainActor in if let self, let source { self.sourceTimedOut(id, source) } } }`, and `cache[id] = (info.sha256, source)`. If `building[id]` is no longer this task (a reset happened during the build), return the source without caching it.
   - Only the call that created the task does the success work above (log, preferences, `onTimeout`, cache). A call that found `building[id]` only does `return try await pending.task.value`.
   - A source returned uncached after a reset gets preferences applied but no `onTimeout`: it is not in the cache, so there is nothing to drop.
   - The PerfLog line text is exactly the one quoted in Context; it replaces the line ticket 01/02 put right after the build, so there is still exactly one `build` log line in `SourceManager`.
4. Add `func sourceTimedOut(_ id: String, _ source: ScriptSource) { if cache[id]?.source === source { cache[id] = nil } }`.
5. `resetSession(_:)` also sets `building[id] = nil`; `resetSessions()` also calls `building.removeAll()`.

## Done when
- [x] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [x] New or changed tests are written but not run (Swift tests cannot run on this PC).
- [x] (run by the implementer) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- Browse a source, go back, browse it again: it opens without a fresh build line in the log (`[source] build` appears once per source per launch).

## Do not
- Add dependencies.
- Touch files not listed above.
- Change `JSHost`.
- Cancel the build `Task` on reset; it is only forgotten (it finishes on its own queue).

## Context
- PRD 4: "When a source call times out, `SourceManager` drops that source's cached instance. The next `source(_:)` call for that id builds a fresh `JSHost`. The stuck script is left to run until it ends."
- Fact (Verified, JSHost.swift): `call` ends with `SourceError.timeout("Source call <method> timed out after <ms> ms")` when the timeout fires; the script itself keeps running and keeps the host's serial queue busy.
- The project builds in Swift 5 language mode (`project.yml` `SWIFT_VERSION: "5.0"`, `Package.swift` `.swiftLanguageMode(.v5)`); Sendable diagnostics are warnings, not errors, and warnings do not fail the build.
- The `onTimeout` → `sourceTimedOut` wiring has no test: `ScriptSource`'s call timeout is a fixed 30 s, and making it configurable is out of scope. Review checks the wiring.
- The implementer's only Done-when step is the `git status` check; the orchestrator runs the build.
- `MangaSource` is class-bound (the existing test compares instances with `===`). `Task` is `Hashable`, so `==` compares two tasks.
- After ticket 02, `SourceManager.source(_:)` is `async` and builds with `try await ScriptSource.make(...)`, then logs `PerfLog.shared.log("source", "build \(id) \(PerfLog.ms(source.host.buildTiming.duration)) ms, main \(source.host.buildTiming.onMain)")`.
