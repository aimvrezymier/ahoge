# 01 — History screen for one source

- **Status:** done
- **Blocked by:** none
- **Change type:** logic
- **Model:** sonnet  <!-- restructures HistoryView's NavigationStack so it can be pushed inside another tab, which haiku is likely to get wrong without a compiler loop -->

## Goal
Each source screen has a clock button in its toolbar. It opens a History screen that lists only that source's history, works like the History tab, and clears only that source's history.

## Files
- modify: `Ahoge/Library/LibraryRepository+History.swift`
- modify: `Ahoge/Features/History/HistoryView.swift`
- modify: `Ahoge/App/Route.swift`
- modify: `Ahoge/Features/Browse/SourceBrowseView.swift`
- modify: `Tests/AhogeTests/UpdatesHistoryTests.swift`

## Interfaces
```swift
// LibraryRepository+History.swift (existing, keep callers working: HistoryView calls history() and clearHistory())
func history() -> [HistoryEntry]                       // becomes history(sourceId: String? = nil)
func clearHistory()                                    // becomes clearHistory(sourceId: String? = nil)
func removeHistory(chapterKey: String)                 // unchanged
func removeHistory(mangaKey: String)                   // unchanged

// New signatures
func history(sourceId: String? = nil) -> [HistoryEntry]   // nil = every source (today's behaviour)
func clearHistory(sourceId: String? = nil)                // nil = DELETE FROM history (today's behaviour)

// HistoryView.swift
struct HistoryView: View {
    init(sourceId: String? = nil)   // nil = the History tab (RootView.swift:170 calls HistoryView(), keep that working)
}

// Route.swift: new case and its RouteView line
case sourceHistory(String)                       // a source id
case .sourceHistory(let id): HistoryView(sourceId: id)

// Facts used
// LibraryManga.sourceId: String; table "manga" (LibraryManga.databaseTableName) with primary key "key"
// history table columns: chapterKey, mangaKey, lastRead
// AppNavigator.push(_:) appends to the selected tab's path (AppNavigator.swift:68)
// SourceManager.installed(_ id: String) -> InstalledSource? ; InstalledSource.name ; LocalSource.info.name == "Local"
```

## Steps
1. **Failing test.** In `Tests/AhogeTests/UpdatesHistoryTests.swift`, add `testHistoryAndClearCanBeLimitedToOneSource()`, in the style of `testHistoryKeepsTheLatestChapterPerManga`:
   - manga `one` on `"en.demo"` (`/m/1`, chapter `/c/1`) and manga `two` on `"en.other"` (`/m/2`, chapter `/d/1`);
   - record history for `/c/1` at 100 and `/d/1` at 200;
   - assert `repo.history().map(\.chapter.url) == ["/d/1", "/c/1"]`, `repo.history(sourceId: "en.demo").map(\.chapter.url) == ["/c/1"]`, and `repo.history(sourceId: "en.none").isEmpty`;
   - call `repo.clearHistory(sourceId: "en.demo")`, then assert `repo.history().map(\.chapter.url) == ["/d/1"]`;
   - call `repo.clearHistory()`, then assert `repo.history().isEmpty`.
2. **Repository.** Rename `history()` to `history(sourceId: String? = nil)`, keep the query, and after the `compactMap` keep only entries where `sourceId == nil || entry.manga.sourceId == sourceId`. Change `clearHistory()` to `clearHistory(sourceId: String? = nil)`: with nil, run today's `DELETE FROM history`; otherwise run `DELETE FROM history WHERE mangaKey IN (SELECT key FROM manga WHERE sourceId = ?)` with `[sourceId]`. Keep `objectWillChange.send()`.
3. **HistoryView.** Add `let sourceId: String?` with `init(sourceId: String? = nil)`. Move everything inside today's `NavigationStack { … }` into a private `content` view, so that:
   - with `sourceId == nil`, `body` is today's `NavigationStack(path: navigator.binding(for: .history)) { content… }`, keeping `.navigationDestination(for: Route.self)` and the `.onChange(of: navigator.tab, initial: true)` reload exactly as now;
   - with a `sourceId`, `body` is `content` alone, with no NavigationStack and no `navigationDestination`, as it is pushed onto the source's tab, which already has both. It reloads with `.onAppear { reload() }`.
   - Both keep `.onChange(of: navigator.reader?.id)` reloading when the reader closes.
   - `reload()` uses `repo.history(sourceId: sourceId)`.
   - The "Clear history" dialog: with a source, its title is `"Clear \(name) history?"`, where `name` is `sources.installed(id)?.name ?? "this source"`, and the button calls `repo.clearHistory(sourceId: sourceId)`. Without a source, the dialog stays exactly as now.
   - Title stays `"History"`. Everything else (search, rows, resume, remove, "downloaded only", empty states) is unchanged.
4. **Route.** Add `case sourceHistory(String)` with a doc comment `/// One source's history (the clock button on a source screen).`, and its `RouteView` line.
5. **SourceBrowseView.** Add a `ToolbarItem(placement: .topBarTrailing)` before the display-mode menu: `NavigationLink(value: Route.sourceHistory(model.sourceId)) { Image(systemName: "clock.arrow.circlepath") }.accessibilityLabel("History")`. Show it for every source, including Local.
6. Run the Done-when command.

## Done when
- [x] `wsl -d Ubuntu-24.04 --cd /mnt/c/Users/keean/Desktop/QuackyDev/projects/ahoge -- bash -lc "xtool dev build -c release"` exits 0, with no new warnings in the changed files.
- [x] Tests written, not run: there is no local XCTest runner and no CI by choice (reader-performance Q26). `grep -n "testHistoryAndClearCanBeLimitedToOneSource" Tests/AhogeTests/UpdatesHistoryTests.swift` prints one line.
## User checks
After the build is installed on the phone over Wi-Fi:
1. Open Browse → Asura Scans. A clock button is in the toolbar. Tap it: History shows only Asura Scans titles, grouped by day.
2. Tap a row: it resumes reading. Close the reader: the list is still there and up to date.
3. Tap "Clear history" there: the dialog says "Clear Asura Scans history?". Confirm. The Asura list is empty, and the History tab still shows other sources' titles.
4. Open the Local source: the clock button is there too.

## Do not
- Add dependencies or change the database schema.
- Touch files not listed above.
- Change the History tab's behaviour, rows or dialogs.
- Push anything (Docs/agent/lessons.md: GitHub only when the user names it).

## Context
Settled decisions (Docs/plans/source-history/DECISIONS.md, approved 2026-11-22):
- Q1: a clock button in the source screen's toolbar opens a "History" screen for that source (not a fourth chip).
- Q2: same as the History tab, filtered to that source: last chapter read per manga, newest first, grouped by day, with search, resume, remove and the "downloaded only" setting.
- Q3: "Clear history" there clears only that source's history; the dialog names the source ("Clear Asura Scans history?").
- Q4: every source, including Local.
- Q5: repository tests for the per-source list and clear, next to UpdatesHistoryTests, plus an xtool build installed over Wi-Fi and a check on the phone.
