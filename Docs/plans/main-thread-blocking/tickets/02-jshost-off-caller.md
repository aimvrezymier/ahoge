# 02 — JSHost builds and evaluates off the caller's thread

- **Status:** todo
- **Blocked by:** 01
- **Change type:** logic
- **Model:** sonnet  <!-- concurrency: JavaScriptCore on a serial queue bridged with checked continuations -->

## Goal
Building a source evaluates its bootstrap and script on the host's own serial queue, and every caller of `SourceManager.source(_:)` awaits it instead of blocking. `JSHost` no longer calls `queue.sync` anywhere, so a stuck script can never block the main thread through it.

## Files
- modify: `Ahoge/SourceRuntime/JS/JSHost.swift`
- modify: `Ahoge/SourceRuntime/JS/ScriptSource.swift`
- modify: `Ahoge/Services/SourceManager.swift`
- modify: `Ahoge/Features/Manga/MangaDetailView.swift` (one `await`)
- modify: `Ahoge/Features/Migration/MigrateSheet.swift` (one `await`)
- modify: `Ahoge/Library/LibraryUpdater.swift` (one `await`)
- modify: `Ahoge/Features/Browse/SourcePreferencesView.swift` (one line)
- modify: `Tests/AhogeTests/JSHostTests.swift`
- modify: `Tests/AhogeTests/SourceFiltersTests.swift`
- modify: `Tests/AhogeTests/SourceManagerTests.swift`

The 4 view/updater files each change one line; the file count is over the usual 5 only because `source(_:)` becoming async must reach every caller in the same ticket for the app to build.

## Interfaces
```swift
// Ahoge/SourceRuntime/JS/JSHost.swift
final class JSHost {
    struct BuildTiming: Equatable { let duration: Duration; let onMain: Bool }   // from ticket 01, kept
    private(set) var buildTiming: BuildTiming                                   // from ticket 01, kept

    /// Builds a host: evaluates the bootstrap and `script` on the host's own queue, then records
    /// which of `probing` the script's `source` object defines as functions.
    static func make(
        script: String,
        http: HTTPClient = HTTPClient(),
        log: @escaping (String) -> Void = { _ in },
        probing: [String] = []
    ) async throws -> JSHost

    /// Whether `source[method]` was a function when the host was built. Reads the answers worked
    /// out in `make`; never touches the queue. A name not in `probing` returns false.
    func hasMethod(_ method: String) -> Bool

    /// Evaluates JavaScript on the host's queue and returns its string value. Tests and diagnostics.
    func evaluate(_ js: String) async -> String?

    /// Sets `source[name]` to the parsed JSON. Enqueued with `queue.async` and returns at once;
    /// calls made after it run after it, as the queue is serial.
    func setSourceProperty(_ name: String, json: String)

    // unchanged:
    func call(_ method: String, _ arguments: [Any], timeout: TimeInterval = 30) async throws -> Data
}

// Ahoge/SourceRuntime/JS/ScriptSource.swift
final class ScriptSource: MangaSource {
    /// The methods `hasMethod` is asked about.
    static let probedMethods = ["preferences", "filters"]
    let host: JSHost
    static func make(script: String, http: HTTPClient = HTTPClient()) async throws -> ScriptSource
    private init(host: JSHost)
    var hasPreferences: Bool { host.hasMethod("preferences") }   // unchanged text
    // popular/latest/search/filters/preferences/applyPreferences/details/chapters/pages: unchanged
}
```

## Steps
1. Tests first.
   - In `JSHostTests`, change the helper to `private func host(_ script: String, stub: StubTransport = .text("")) async throws -> JSHost { try await JSHost.make(script: script, http: HTTPClient(transport: stub), probing: ["pages", "preferences", "filters"]) }`. Every test that calls `host(...)` becomes `async throws` and uses `try await host(...)`; every `h.evaluate(...)` becomes `await h.evaluate(...)` (for the `XCTAssertEqual` lines, assign `let v = await h.evaluate(...)` first, then assert, as `XCTAssertEqual` cannot take `await` inside its autoclosure).
   - In `testErrorsAndMissingMethods`, the two `XCTAssertThrowsError(try host(...))` lines become `do { _ = try await host("var x = 1;"); XCTFail("expected noSourceAssigned") } catch SourceError.noSourceAssigned {}` and `do { _ = try await host("var source = {"); XCTFail("expected a script error") } catch SourceError.script {}` (the same errors the old `init` threw).
   - Add `@MainActor func testBuildRunsOffTheCallersThread() async throws`: `let h = try await host("var source = {};")`, assert `XCTAssertFalse(h.buildTiming.onMain)`.
   - Add `func testHasMethodReflectsTheScriptAtBuild() async throws`: script `var source = { filters: async function () { return []; } };`; assert `h.hasMethod("filters")` is true, `h.hasMethod("preferences")` is false, `h.hasMethod("popular")` is false (not probed).
   - Add `func testHasMethodAndSetSourcePropertyReturnWhileACallIsStuck() async throws`: script `var source = { pages: function () { var t = Date.now(); while (Date.now() - t < 2000) {} return []; }, preferences: function () { return []; } };`. Start `let stuck = Task { try? await h.call("pages", ["/c"], timeout: 5) }`, `try await Task.sleep(nanoseconds: 200_000_000)`, then `let start = Date()`, call `_ = h.hasMethod("preferences")` and `h.setSourceProperty("prefs", json: "{\"a\":1}")`, assert `Date().timeIntervalSince(start) < 0.1`. Then `_ = await stuck.value` and assert `await h.evaluate("source.prefs.a")` equals `"1"`.
   - In `SourceFiltersTests`, the two `try ScriptSource(script: ...)` become `try await ScriptSource.make(script: ...)` (both tests are already `async throws`).
2. In `JSHost`, make `init` private and cheap: `private init(context: JSContext, http: HTTPClient, log: @escaping (String) -> Void)` stores the properties, sets `buildTiming = BuildTiming(duration: .zero, onMain: false)` and evaluates nothing.
3. Add `private var definedMethods: Set<String> = []`.
4. Implement `static func make(...)`: create the `JSContext` (throw `SourceError.script("JavaScriptCore is unavailable")` if nil), build the host with the private init, then `try await withCheckedThrowingContinuation { continuation in host.queue.async { ... } }`. Inside the block run exactly what the old `init` ran inside `queue.sync` (start clock, `installNatives()`, bootstrap, script, exception checks, `source = value`, `buildTiming = BuildTiming(duration: ..., onMain: Thread.isMainThread)`), then fill `definedMethods` with each name in `probing` for which `source.objectForKeyedSubscript(name)` is an instance of the context's `Function` (the same test the old `hasMethod` used). Resume with `()` on success or the thrown error on failure. Return the host.
5. Replace `hasMethod` with `definedMethods.contains(method)`.
6. `evaluate` becomes `async`: `await withCheckedContinuation { continuation in queue.async { ...same body...; continuation.resume(returning: result) } }`.
7. `setSourceProperty`: replace `queue.sync {` with `queue.async { [self] in` and keep the body.
8. `ScriptSource`: add `static let probedMethods`, a `private init(host: JSHost)`, and `static func make(script:http:) async throws -> ScriptSource { ScriptSource(host: try await JSHost.make(script: script, http: http, probing: probedMethods)) }`. Remove the old `init(script:http:)`.
9. `SourceManager.source(_:)` becomes `func source(_ id: String) async throws -> any MangaSource`, and its build line becomes `let source = try await ScriptSource.make(script: try extensions.scriptText(for: id), http: HTTPClient(jar: jar))`. Nothing else in `SourceManager` changes in this ticket. Two callers that miss the cache for the same id at once may each build a host, and the later write to `cache[id]` wins; that is accepted here, as ticket 03 adds the shared build and the timeout drop. Write the cache entry as today, with `info.sha256` read before the await.
10. Add `await` at the 4 call sites that call `source(_:)` without it (all are already inside `async` functions):
    - `Ahoge/Features/Manga/MangaDetailView.swift`, in `private func refresh() async`: `let source = try sources.source(ref.sourceId)` → `let source = try await sources.source(ref.sourceId)`.
    - `Ahoge/Features/Migration/MigrateSheet.swift`, in `private func load() async`: `let source = try sources.source(target.sourceId)` → `let source = try await sources.source(target.sourceId)`.
    - `Ahoge/Library/LibraryUpdater.swift`, inside the `Task { @MainActor in ... }` loop: `let source = try sources.source(title.sourceId)` → `let source = try await sources.source(title.sourceId)`.
    - `Ahoge/Features/Browse/SourcePreferencesView.swift:17`: `.task { hasPreferences = (try? sources.source(sourceId).hasPreferences) ?? false }` → `.task { hasPreferences = (try? await sources.source(sourceId))?.hasPreferences ?? false }`.
    The other 6 call sites (`DownloadManager.swift:390`, `PageProvider.swift:29`, `GlobalSearch.swift:39`, `SourceBrowseView.swift:34` and `:173`, `SourcePreferencesView.swift:52`) already sit in a `try await` expression and compile unchanged.
11. In `SourceManagerTests.testCachesUntilScriptChangesAndReportsMissing`: `let first = try await manager.source("en.demo")`; `let again = try await manager.source("en.demo")` then `XCTAssertTrue(again === first)`; replace the `XCTAssertThrowsError` with `do { _ = try await manager.source("en.missing"); XCTFail("expected notInstalled") } catch { XCTAssertEqual(error as? SourceError, .notInstalled("en.missing")) }`.

## Done when
- [ ] `grep -n "queue.sync" Ahoge/SourceRuntime/JS/JSHost.swift` prints nothing.
- [ ] `grep -n "init(script" Ahoge/SourceRuntime/JS/JSHost.swift Ahoge/SourceRuntime/JS/ScriptSource.swift` prints nothing.
- [ ] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [ ] New or changed tests are written but not run (Swift tests cannot run on this PC).
- [ ] (run by the implementer) `git status --short -- Ahoge Tests` lists only the files in Files.

## Do not
- Add dependencies.
- Touch files not listed above.
- Change any call site beyond adding the `await` described in step 10.
- Change `call(_:_:timeout:)`.
- Use any private JavaScriptCore API (for example `JSContextGroupSetExecutionTimeLimit`).

## Context
- PRD 1: "`SourceManager.source(_:)` is `async`. On a cache miss, the `JSHost` bootstrap and source script are evaluated on the host's own queue, not on the calling thread."
- PRD 2 and 3 as amended by Q17: `evaluate` becomes async; `hasMethod` stays synchronous but reads answers worked out once at build; `setSourceProperty` stays synchronous but enqueues with `queue.async` and returns at once. None of them may use `queue.sync`.
- Fact (Verified, JSHost.swift): the queue is `private let queue = DispatchQueue(label: "ahoge.jshost")`, serial. `call` already uses `queue.async`.
- Fact (Verified): `hasMethod` is called with "preferences" (ScriptSource.hasPreferences, preferences(), applyPreferences) and "filters" (ScriptSource.filters()). No other names in the app.
- The orchestrator commits each ticket before the next starts, so ticket 01 is committed when this ticket begins and `git status` shows only this ticket's files.
- Swift 5 language mode (`project.yml` `SWIFT_VERSION: "5.0"`, `Package.swift` `.swiftLanguageMode(.v5)`): Sendable diagnostics are warnings and do not fail the build.
- The `BuildTiming` and PerfLog line come from ticket 01; `SourceManager` already logs `source.host.buildTiming` after building, and that line stays.
