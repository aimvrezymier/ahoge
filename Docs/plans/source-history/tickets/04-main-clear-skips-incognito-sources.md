# 04 — Main "Clear all history" skips incognito sources

- **Status:** todo
- **Blocked by:** 02
- **Change type:** logic
- **Model:** haiku

## Goal
"Clear all history" in the main History tab clears only what that tab shows. History of per-source incognito sources is kept, and stays clearable from each source's own History screen.

## Files
- modify: `Ahoge/Library/LibraryRepository+History.swift`
- modify: `Tests/AhogeTests/UpdatesHistoryTests.swift`

## Interfaces
```swift
// LibraryRepository+History.swift (existing, keep the signature)
func clearHistory(sourceId: String? = nil)
// nil: today runs "DELETE FROM history". Becomes: delete only rows whose manga's source is NOT in the per-source incognito list.
// a source id: unchanged ("DELETE FROM history WHERE mangaKey IN (SELECT key FROM manga WHERE sourceId = ?)").

// LibraryRepository+Reader.swift (from ticket 02, use it, don't change it)
func hiddenFromHistory(sourceId: String) -> Bool
// Pref.incognitoSources: Key<[String]>, read with .value(in: preferences)
// Callers: HistoryView.swift:110 `repo.clearHistory(sourceId: sourceId)` (nil on the History tab); UpdatesHistoryTests.swift:76 and :97 call clearHistory() with no incognito sources, so they keep passing.
```

## Steps
1. **Failing test.** In `Tests/AhogeTests/UpdatesHistoryTests.swift`, add `testMainClearKeepsIncognitoSources`. Use isolated defaults the way `ReaderRepositoryTests` does (`UserDefaults(suiteName:)` with a UUID, removed in `defer`), set `repo.preferences` to it, and `Pref.incognitoSources.set(["en.hidden"], in: defaults)`. Make manga `one` on `"en.demo"` (`/m/1`, chapter `/c/1`) and `two` on `"en.hidden"` (`/m/2`, chapter `/d/1`), and record history for both. Call `repo.clearHistory()`. Assert `repo.history(sourceId: "en.demo").isEmpty` and `repo.history(sourceId: "en.hidden").map(\.chapter.url) == ["/d/1"]`. Then call `repo.clearHistory(sourceId: "en.hidden")` and assert `repo.history(sourceId: "en.hidden").isEmpty`.
2. **Repository.** In the `nil` branch of `clearHistory`, read `let hidden = Pref.incognitoSources.value(in: preferences)`. If `hidden` is empty, keep `DELETE FROM history`. Otherwise run `DELETE FROM history WHERE mangaKey NOT IN (SELECT key FROM manga WHERE sourceId IN (<one ? per id>))` with `StatementArguments(hidden)`. Keep `objectWillChange.send()`.
3. Run the Done-when commands.

## Done when
- [ ] `wsl -d Ubuntu-24.04 --cd /mnt/c/Users/keean/Desktop/QuackyDev/projects/ahoge -- bash -lc "xtool dev build -c release"` exits 0, with no new warnings in the changed files. From Git Bash, prefix it with `MSYS_NO_PATHCONV=1`.
- [ ] Tests written, not run (no local XCTest runner; reader-performance Q26). `grep -n "testMainClearKeepsIncognitoSources" Tests/AhogeTests/UpdatesHistoryTests.swift` prints one line.

## User checks
- With a source in incognito and read history in it, tap "Clear history" in the main History tab and confirm. The main History is empty, and that source's own History still lists its titles.

## Do not
- Add dependencies or change the schema.
- Touch files not listed above, including the dialog text in HistoryView.
- Change `clearHistory(sourceId:)` for a non-nil source.

## Context
- Q11 (DECISIONS.md, 2026-11-22): "Clear all history" in the main History clears only what the main History shows and skips per-source incognito sources; their history is cleared from that source's own History screen. (rejected: clearing every source, including hidden history)
- Q6/Q8: per-source incognito sources save history as normal and are hidden from the main History by the current incognito list.
