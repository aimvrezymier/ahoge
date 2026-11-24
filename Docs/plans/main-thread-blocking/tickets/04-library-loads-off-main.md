# 04 — Library loads off the main thread, with a loading screen

- **Status:** done
- **Blocked by:** 01
- **Change type:** logic
- **Model:** sonnet  <!-- changes the startup path: detached database work handed back to the main actor -->

## Goal
At launch, the database is opened, migrated and read in a detached task, so the main thread draws a themed loading screen instead of freezing. Navigation is restored before the first screen shows. A failed open shows the existing error screen, and Retry loads in the background too.

## Files
- modify: `Ahoge/Library/LibraryRepository.swift`
- modify: `Ahoge/App/AppServices.swift`
- modify: `Ahoge/App/AhogeApp.swift`
- modify: `Tests/AhogeTests/AppServicesTests.swift`

## Interfaces
```swift
// Ahoge/Library/LibraryRepository.swift  (@MainActor final class LibraryRepository: ObservableObject)
/// What launch reads from the database, read off the main thread.
struct LibrarySnapshot {
    let library: [LibraryManga]
    let categories: [MangaCategory]
    let links: [(mangaKey: String, categoryId: Int64)]
}
/// Migrates `db` and reads the snapshot. Logs the PerfLog "library load" line (moved here from init).
nonisolated static func readSnapshot(_ db: any DatabaseWriter) throws -> LibrarySnapshot
/// Designated init: fills `loaded`, `categories` and `categoryLinks` from the snapshot. No database reads.
init(db: any DatabaseWriter, snapshot: LibrarySnapshot)
/// Kept for tests and `inMemory()`: `self.init(db: db, snapshot: try Self.readSnapshot(db))`.
convenience init(db: any DatabaseWriter) throws
/// Opens Application Support/library.sqlite in a detached task.
static func load() async throws -> LibraryRepository
/// Opens, migrates and reads `file` in a detached task, then builds the repository on the main actor.
static func load(at file: URL) async throws -> LibraryRepository
// existing, kept: static func open() throws, static func open(at:) throws, static func inMemory() throws

// Ahoge/App/AppServices.swift  (@MainActor final class AppServices: ObservableObject)
enum State {
    case loading
    case loaded(Loaded)
    case failed(Error)
}
init(
    extensions: ExtensionStore,
    sources: SourceManager,
    open: @escaping @MainActor () async throws -> LibraryRepository = { try await LibraryRepository.load() },
    onLoaded: @escaping @MainActor (LibraryRepository) -> Void = { AppNavigator.shared.restore(repo: $0) }
)
/// Starts a load (Retry). Does nothing while one is running.
func load()
/// Waits for the current load and returns its result: the services, or nil if it failed.
func ready() async -> Loaded?

/// Shown while the library loads: the theme's background, and a spinner after 0.5 s.
struct LibraryLoadingView: View
```

## Steps
1. Tests first, in `Tests/AhogeTests/AppServicesTests.swift` (class stays `@MainActor`):
   - `makeServices` passes `open: { try LibraryRepository.open(at: database) }` and `onLoaded: { _ in }` (a sync throwing closure fits the async parameter).
   - `testLoadsFromADatabaseFile` becomes `async throws`: assert `services.state` is `.loading` right after init, then `let loaded = await services.ready()`, `XCTAssertNotNil(loaded)` and `guard case .loaded = services.state`.
   - `testReportsTheErrorThenRetrySucceedsOnceThePathIsFixed` becomes `async throws`: `_ = await services.ready()` before checking `.failed`; after removing the folder, `services.load()` then `_ = await services.ready()` before checking `.loaded`.
   - Add `func testRestoresNavigationBeforeShowingTheLibrary() async throws`. Declare, inside the test, `final class Probe { var services: AppServices?; var calls = 0; var wasLoading = false }` and `let probe = Probe()`. Build `AppServices` directly (same `ExtensionStore` setup as `makeServices`, a good database file in a new temporary folder) with `open: { try LibraryRepository.open(at: database) }` and `onLoaded: { _ in probe.calls += 1; if case .loading = probe.services?.state { probe.wasLoading = true } }`, then set `probe.services = services`. (The load runs in a `Task`, so it cannot reach `onLoaded` before `probe.services` is set.) After `_ = await services.ready()`, assert `probe.calls == 1` and `probe.wasLoading`.
2. `LibraryRepository`: add `LibrarySnapshot` and `readSnapshot(_:)` holding what `init(db:)` does today: `try Self.migrator.migrate(db)`, the `db.read` of library titles with `withChapters`, the categories read, and the `mangaCategory` rows (as `(mangaKey:, categoryId:)` tuples). Move the ticket 01 timing into it: Build `links` with `try Row.fetchAll(db, sql: "SELECT mangaKey, categoryId FROM mangaCategory").map { (mangaKey: $0["mangaKey"], categoryId: $0["categoryId"]) }` (duplicates are harmless; `categoryLinks` is a `Set`). Take `let start = ContinuousClock.now` before the migration, and after the links are read (the last read) log exactly:
   `PerfLog.shared.log("app", "library load \(PerfLog.ms(ContinuousClock.now - start)) ms, \(library.count) titles, \(library.reduce(0) { $0 + $1.chapters.count }) chapters, main \(Thread.isMainThread)")`
   where `library` is the title array just read. This is ticket 01's line with `loaded` replaced by that array. Remove the ticket 01 timing and log from `init`.
3. Make `init(db:snapshot:)` the designated init: set `self.db = db`, then fill from the snapshot with today's loops: `for manga in snapshot.library { loaded[manga.key] = manga }`, `categories = snapshot.categories`, and `for link in snapshot.links { categoryLinks[link.mangaKey, default: []].insert(link.categoryId) }`. Make `init(db:) throws` a `convenience init` calling it, so every existing `LibraryRepository(db:)` caller and `open(at:)` keep working.
4. Add `static func load(at file: URL) async throws -> LibraryRepository`: `let (db, snapshot) = try await Task.detached(priority: .userInitiated) { let db = try DatabaseQueue(path: file.path); return (db, try readSnapshot(db)) }.value`, then `return LibraryRepository(db: db, snapshot: snapshot)`. Add `static func load() async throws` that finds the Application Support folder exactly as `open()` does and calls `load(at:)`.
5. `AppServices`: add `case loading`; store `open` and `onLoaded`; add `private var loadTask: Task<Void, Never>?`. `init` sets `state = .loading` and calls `load()`. `load()`: if `loadTask` is running (not nil), return; set `state = .loading`; start `loadTask = Task { @MainActor in defer { loadTask = nil }; ... }` (the `defer` clears it on the failure path too, so Retry works) that awaits `open()`, logs and sets `.failed(error)` on error (same log line as `make` today), otherwise runs the rest of today's `make` (cache clearing, `DownloadManager`, `LibraryUpdater`, `BackgroundRefresh.context`), then calls `onLoaded(library)`, then sets `state = .loaded(...)`. `ready()`: `await loadTask?.value`, then return the `Loaded` if `state` is `.loaded`, else nil. Remove the static `make`.
6. Add `LibraryLoadingView` in `AppServices.swift` next to `DatabaseErrorView`: it reads `@AppStorage(Pref.theme.name) var theme = AppTheme.standard` and `@AppStorage(Pref.pureBlack.name) var pureBlack = false`, fills the screen with `theme.palette(pureBlack: pureBlack).background.color.ignoresSafeArea()`, and overlays a `ProgressView()` tinted `palette.primary.color` only once `@State var showSpinner` turns true from `.task { try? await Task.sleep(for: .milliseconds(500)); showSpinner = true }`. It also reads `@AppStorage(Pref.themeMode.name) var mode = ThemeMode.system` and applies `.preferredColorScheme(mode.colorScheme)`, as `RootView` does (`RootView.swift:10,57`), so a Light or Dark setting shows the right background while loading.
7. `AhogeApp`: add `case .loading: LibraryLoadingView()` to the `switch`. Remove `restoreNavigation(_:)` and both calls to it (init and the Retry closure); Retry becomes `retry: { services.load() }`.

## Done when
- [x] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [x] In Git Bash (or the Grep tool), `grep -n "restoreNavigation" Ahoge/App/AhogeApp.swift` prints nothing.
- [x] New or changed tests are written but not run (Swift tests cannot run on this PC).
- [x] (run by the implementer) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- Force-quit and open the app with reader perf logging on: the `[app] library load` line now says `main false`. The app opens on the screen it was on before.
- With a large library, the themed background shows briefly; no white flash and no spinner if the load is quick.

## Do not
- Add dependencies.
- Touch files not listed above. `BackgroundRefresh` waiting is ticket 05.
- Load chapters lazily or change how views read the repository.
- Change `DatabaseErrorView`.

## Context
- PRD 5: "`AppServices` starts in a loading state and opens the library off the main thread. When the load ends it becomes `loaded` or `failed`, as today."
- PRD 6: "While `AppServices` is loading, the app shows a plain screen in the app's theme. A small spinner appears on it only once the load has taken over 0.5 s."
- PRD 7: the "Could not open the library" screen is shown as today, and Retry also opens the library off the main thread.
- PRD 8: navigation is restored once the library has loaded, before the first screen shows.
- Fact (Verified): `LibraryRepository.init(db:)` today runs `try Self.migrator.migrate(db)`, reads `LibraryManga.filter(Column(LibraryManga.CodingKeys.inLibrary) == true)` through `Self.withChapters(_:_:)` (already `nonisolated static`), reads `MangaCategory.order(Column("sort"))`, and reads `SELECT mangaKey, categoryId FROM mangaCategory` into `categoryLinks[row["mangaKey"], default: []].insert(row["categoryId"])`. `migrator` is already `nonisolated static`.
- Fact (Verified): `AppNavigator.shared.restore(repo:)` exists (`AppNavigator.swift:107`, `restore(from defaults: UserDefaults = .standard, repo: LibraryRepository)`).
- Fact (Verified): RootView builds its palette with `theme.palette(pureBlack: pureBlack)` from `@AppStorage(Pref.theme.name)` and `@AppStorage(Pref.pureBlack.name)`; `palette.background.color` and `palette.primary.color` exist.
- Swift 5 language mode (`project.yml` `SWIFT_VERSION: "5.0"`, `Package.swift` `.swiftLanguageMode(.v5)`): passing `LibraryManga` (a class) out of the detached task gives at most a warning, not an error. Leave such warnings as they are; do not add `@unchecked Sendable` or `nonisolated(unsafe)` to silence them.
- The orchestrator commits each ticket before the next starts, so tickets 01-03 are committed when this ticket begins and `git status` shows only this ticket's files.
