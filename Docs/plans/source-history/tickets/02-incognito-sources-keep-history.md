# 02 — Incognito sources keep their history, hidden from the main History

- **Status:** done
- **Blocked by:** 01
- **Change type:** logic
- **Model:** sonnet  <!-- changes what three save paths and two read paths do, and rewrites an existing test; mistakes here silently lose reading progress -->

## Goal
A source in the per-source incognito list saves history, reading time and progress like any other source, but the main History list and Statistics leave it out. Global Incognito mode still saves nothing.

## Files
- modify: `Ahoge/Library/LibraryRepository+Reader.swift`
- modify: `Ahoge/Library/LibraryRepository+History.swift`
- modify: `Ahoge/Library/LibraryRepository.swift`
- modify: `Ahoge/Library/LibraryStatistics.swift`
- modify: `Ahoge/Features/More/StatisticsView.swift`
- modify: `Tests/AhogeTests/ReaderRepositoryTests.swift`
- modify: `Tests/AhogeTests/UpdatesHistoryTests.swift`
- modify: `Tests/AhogeTests/LibraryStatisticsTests.swift`

## Interfaces
```swift
// LibraryRepository+Reader.swift (existing, keep unchanged: AppNavigator.swift:130 uses it for the navigation snapshot)
func isIncognito(sourceId: String) -> Bool   // global OR per-source

// New, same file
/// Global Incognito mode: nothing is saved for any source.
func savesNothing() -> Bool                   // Pref.incognito.value(in: preferences)
/// Per-source incognito: saved as usual, but left out of the main History and Statistics.
func hiddenFromHistory(sourceId: String) -> Bool   // Pref.incognitoSources.value(in: preferences).contains(sourceId)

// LibraryRepository+History.swift (from ticket 01)
func history(sourceId: String? = nil) -> [HistoryEntry]
// nil now means "the main History": every source except those hiddenFromHistory.
// A source id returns that source's entries, hidden or not.

// LibraryStatistics.swift (existing signature gains a defaulted parameter)
static func compute(manga: [LibraryManga], history: [String: Int], downloaded: [String: Int], hiddenSources: Set<String> = []) -> Stats
// readSeconds skips titles whose sourceId is in hiddenSources; every other count is unchanged.
```

## Steps
1. **Failing tests.**
   - `ReaderRepositoryTests.swift`: replace `testIncognitoSourceSavesNoProgressOrHistory` with `testIncognitoSourceSavesProgressButHidesFromMainHistory`. Same setup (`Pref.incognitoSources.set(["en.demo"], in: repo.preferences)`). After `saveProgress(first, page: 9, pageCount: 10)` and `recordHistory(first)`, assert `first.lastPageRead == 9`, `first.read == true`, `manga.lastReadAt != nil`, `repo.history().isEmpty`, and `repo.history(sourceId: "en.demo").count == 1`. Then `Pref.incognitoSources.set([], in: repo.preferences)` and assert `repo.history().count == 1`.
   - `ReaderRepositoryTests.swift`: add `testGlobalIncognitoStillSavesNothing`. With `Pref.incognito.set(true, in: repo.preferences)`, `saveProgress(first, page: 9, pageCount: 10)` and `recordHistory(first)` leave `first.lastPageRead == 0`, `first.read == false`, `manga.lastReadAt == nil`, and `repo.history(sourceId: "en.demo").isEmpty`.
   - `ReaderRepositoryTests.swift`: keep `testGlobalIncognitoCoversEverySource` as it is; it must still pass. (Corrected after the build: the ticket first placed it in `UpdatesHistoryTests.swift`, whose reading-time test is `testReadingTimeAddsUpAndSkipsIncognito`, also global and also kept.) Add `testIncognitoSourceKeepsReadingTime`: like that test, but set `Pref.incognitoSources.set(["en.demo"], in: defaults)` instead of `Pref.incognito`, and assert `timeRead == 1065` after adding 40, 25 and 1000.
   - `LibraryStatisticsTests.swift`: add `testHiddenSourcesAreLeftOutOfReadingTime`. Build two titles on two sources with history seconds for one chapter each, call `compute(..., hiddenSources: [<first source>])`, and assert `readSeconds` equals only the second title's seconds, while `titles` and `chaptersRead` still count both.
2. **Repository.** Add `savesNothing()` and `hiddenFromHistory(sourceId:)`. In `recordHistory` (LibraryRepository+History.swift:21), `addReadingTime` (:76) and `saveProgress` (LibraryRepository.swift:295), replace `isIncognito(sourceId: chapter.sourceId)` with `savesNothing()`. In `history(sourceId:)`, when `sourceId == nil`, also drop entries where `hiddenFromHistory(sourceId: entry.manga.sourceId)`.
3. **Statistics.** Add `hiddenSources: Set<String> = []` to `compute`, and skip the `readSeconds` line for titles whose `sourceId` is in it. In `StatisticsView`, pass `hiddenSources: Set(Pref.incognitoSources.value(in: repo.preferences))`.
4. Do not change `isIncognito(sourceId:)` or `AppNavigator`.
5. Run the Done-when commands.

## Done when
- [x] `wsl -d Ubuntu-24.04 --cd /mnt/c/Users/keean/Desktop/QuackyDev/projects/ahoge -- bash -lc "xtool dev build -c release"` exits 0, with no new warnings in the changed files. From Git Bash, prefix it with `MSYS_NO_PATHCONV=1`.
- [x] Tests written, not run (no local XCTest runner; reader-performance Q26). `grep -c "func test" Tests/AhogeTests/ReaderRepositoryTests.swift` is one more than before.
- [x] `grep -rn "isIncognito(sourceId: chapter.sourceId)" Ahoge` prints nothing.

## User checks
- Turn on "Incognito for this source" for a source and read a chapter. Its History screen lists it, the main History tab does not, and reopening the chapter resumes on the right page.
- Turn on global Incognito mode in More and read a chapter of another source: it shows in neither History, and its page is not saved.

## Do not
- Add dependencies or change the database schema.
- Touch files not listed above, including `AppNavigator.swift` and any UI text (ticket 03 does the wording).
- Change `isIncognito(sourceId:)`.

## Context
Settled (Docs/plans/source-history/DECISIONS.md, approved 2026-11-22):
- Q6: incognito sources save history and reading progress as normal (history row, reading time, last page, read marks, lastReadAt); the source is only hidden from the main History tab.
- Q7/Q10: global Incognito mode stays as it is and saves nothing.
- Q8: the main History hides by the current per-source incognito list at display time, with no schema change; turning incognito off shows the history again.
- Q9: Statistics leaves out the reading time of incognito sources; the Library "Last read" sort still uses them.
- Verified: today `isIncognito(sourceId:)` (LibraryRepository+Reader.swift:25) is global OR per-source and guards `recordHistory`, `addReadingTime` and `saveProgress`; `AppNavigator.swift:130` also uses it for the navigation snapshot, which stays as it is.
