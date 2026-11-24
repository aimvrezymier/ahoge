# 06 — Apply preferences inside the build, and time out a build that never ends

- **Status:** done
- **Blocked by:** 03
- **Change type:** logic
- **Model:** sonnet  <!-- a race between an unstructured Task and a timer, settled once on the main actor -->

## Goal
Every caller of `SourceManager.source(_:)`, including one that joined a build already running, gets a source whose saved preferences were applied before any call it makes. A wait for a build whose script never finishes evaluating ends with `SourceError.timeout` at most `buildTimeout` seconds after that caller started waiting (a caller that joins a running build gets its own `buildTimeout` window), and the next request for that source starts a fresh build instead of waiting on the stuck one.

## Why
Final review of the feature (2026-11-24), 2 medium findings. (1) `applyPreferences` ran only in the creating caller's continuation after `await task.value`, and joiners can be resumed first, so a joiner's first call could run with `this.prefs` undefined. (2) The build had no timeout, so a script stuck at the top level left `building[id]` set forever and every later request for that source waited on it.

## Files
- modify: `Ahoge/Services/SourceManager.swift`
- modify: `Tests/AhogeTests/SourceManagerTests.swift`

## Interfaces
```swift
// Ahoge/Services/SourceManager.swift
@MainActor
final class SourceManager: ObservableObject {
    /// How long a build may take before `source(_:)` gives up on it with `SourceError.timeout`.
    let buildTimeout: TimeInterval
    init(extensions: ExtensionStore, buildTimeout: TimeInterval = 30)   // existing init gains the parameter
    func source(_ id: String) async throws -> any MangaSource        // unchanged signature
    /// Waits for `task`, or throws `SourceError.timeout` once `buildTimeout` has passed, whichever is first.
    private func awaitBuild(_ task: Task<ScriptSource, Error>, id: String) async throws -> ScriptSource
}

/// Settles a build wait once, from whichever of the build or the timer finishes first.
/// Not main-actor isolated: the continuation body that uses it is nonisolated (fix round 1).
private final class BuildWait: @unchecked Sendable {
    private let lock = NSLock()
    private var settled = false
    var timer: Task<Void, Never>?
    func claim() -> Bool   // true for the first caller only
}

// Existing, used as is:
// enum SourcePreferenceStore { static func json(for sourceId: String, in defaults: UserDefaults = .standard) -> String
//                              static func set(_ value: SourcePreferenceValue, for key: String, sourceId: String, in defaults: UserDefaults = .standard)
//                              static func name(for sourceId: String) -> String }
// enum SourcePreferenceValue { case bool(Bool), string(String) }
// ScriptSource.make(script:http:) async throws -> ScriptSource; ScriptSource.applyPreferences(json:) (does nothing unless the script defines `preferences`)
// enum SourceError { case timeout(String), ... }
```

## Steps
1. Tests first, in `Tests/AhogeTests/SourceManagerTests.swift`:
   - Change the helper to `private func makeManager(script: String = "var source = { popular: async function () { return { manga: [], hasNextPage: false }; } };", buildTimeout: TimeInterval = 30) async throws -> SourceManager`, using `script` where the fixed script was and returning `SourceManager(extensions: store, buildTimeout: buildTimeout)`. Existing tests keep calling `makeManager()`.
   - Add `func testABuildThatNeverEndsTimesOut() async throws`: `let manager = try await makeManager(script: "var t = Date.now(); while (Date.now() - t < 3000) {} var source = {};", buildTimeout: 0.3)`; `let start = Date()`; `do { _ = try await manager.source("en.demo"); XCTFail("expected timeout") } catch SourceError.timeout {}`; `XCTAssertLessThan(Date().timeIntervalSince(start), 2)`.
   - Add `func testJoinersGetSavedPreferences() async throws`: `defer { UserDefaults.standard.removeObject(forKey: SourcePreferenceStore.name(for: "en.demo")) }`; `SourcePreferenceStore.set(.string("x"), for: "mode", sourceId: "en.demo")`; script `var source = { preferences: async function () { return []; }, popular: async function () { return { manga: [{ url: (this.prefs && this.prefs.mode) || "none", title: "t", cover: "" }], hasNextPage: false }; } };`; `async let a = manager.source("en.demo")`; `async let b = manager.source("en.demo")`; `let (x, y) = try await (a, b)`; for each of `x` and `y`, `let page = try await $0.popular(page: 1)` and `XCTAssertEqual(page.manga.first?.url, "x")`.
2. Add `let buildTimeout: TimeInterval` and the `buildTimeout` init parameter (default 30, same as `JSHost.call`).
3. In `source(_:)`, read `let prefs = SourcePreferenceStore.json(for: id)` before creating the build task, and make the task `Task { let made = try await ScriptSource.make(script: script, http: HTTPClient(jar: jar)); made.applyPreferences(json: prefs); return made }`. Replace the later `source.applyPreferences(json: SourcePreferenceStore.json(for: id))` line with `let latest = SourcePreferenceStore.json(for: id); if latest != prefs { source.applyPreferences(json: latest) }`, so a setting saved while the build ran (when `preferencesChanged(_:)` had no cached instance to update) still reaches the new source. Everything else after the await (current check, PerfLog line, `onTimeout`, cache) stays.
4. Add `BuildWait` (file scope, below the class) and `awaitBuild(_:id:)`:
   ```swift
   private func awaitBuild(_ task: Task<ScriptSource, Error>, id: String) async throws -> ScriptSource {
       let timeout = buildTimeout
       let wait = BuildWait()
       return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ScriptSource, Error>) in
           func settle(_ result: Result<ScriptSource, Error>) {
               guard !wait.settled else { return }
               wait.settled = true
               wait.timer?.cancel()
               continuation.resume(with: result)
           }
           wait.timer = Task { @MainActor in
               try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
               if Task.isCancelled { return }
               settle(.failure(SourceError.timeout("Source build \(id) timed out after \(Int(timeout * 1000)) ms")))
           }
           Task { @MainActor in settle(await task.result) }
       }
   }
   ```
5. Use it in both waits: the joiner path becomes `return try await awaitBuild(pending.task, id: id)`, and the creator's `let source = try await task.value` becomes `let source = try await awaitBuild(task, id: id)`. The creator's existing `catch` already clears `building[id]` when it is still this task, so after a timeout the next request builds again.

## Done when
- [x] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [x] New or changed tests are written but not run (Swift tests cannot run on this PC).
- [x] (run by the implementer) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- With reader perf logging on, open a source whose settings you changed from two places at once (Browse and its settings screen): the results follow your saved settings.

## Do not
- Add dependencies.
- Touch files not listed above, including `JSHost.swift` and `ScriptSource.swift`.
- Cancel the build task on timeout; it is only forgotten (its script runs on until it ends, as PRD requirement 4 allows).
- Use a task group for the race: a group waits for every child on exit, and `await task.value` ignores cancellation, so a stuck build would hang the group.

## Context
- PRD 1: "`SourceManager.source(_:)` is `async`. On a cache miss, the `JSHost` bootstrap and source script are evaluated on the host's own queue." PRD 4: a timed-out source is dropped so the next call builds a fresh `JSHost`; the stuck script is left to run. PRD goal: "a stuck source no longer blocks the app or its own later calls."
- Fact (Verified, SourceManager.swift after ticket 03): `building: [String: (sha256: String, task: Task<ScriptSource, Error>)]`; the creator stores the task, awaits it, clears `building[id]` if still current, logs the `build` PerfLog line, applies preferences, sets `onTimeout` and caches; joiners `return try await pending.task.value`.
- Fact (Verified): `ScriptSource.applyPreferences(json:)` calls `host.setSourceProperty`, which enqueues on the host's serial queue and returns at once, so calls made after it see the prefs.
- A `Task { ... }` created inside a `@MainActor` method runs on the main actor, so `applyPreferences` inside the build task runs before `task.value` resolves for anyone.
- Swift 5 language mode: Sendable diagnostics are warnings and do not fail the build.
- The orchestrator commits each ticket before the next starts.
