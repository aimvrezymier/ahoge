# Decisions: source-history

## Request
i want to add a new feature adding a history on each sources, eg, asurascans, then there should be a history section too, only on that source.. is that possible?

## Settled
- Fact (Verified, Ahoge/Features/History/HistoryView.swift): the global History tab shows the last chapter read of each manga, newest first, grouped by day. It has search, a resume button, remove per chapter or per manga, "Clear history" for everything, and it respects the "downloaded only" setting.
- Fact (Verified, Ahoge/Library/LibraryRepository+History.swift:38-62): `history()` groups the `history` table by `mangaKey` and returns `HistoryEntry(manga, chapter, lastRead)`. `LibraryManga` has `sourceId` (LibraryRepository.swift:65), so a per-source list is a filter on the existing data with no schema change. `clearHistory()` deletes every row, and there is no per-source clear yet.
- Fact (Verified, Ahoge/Features/Browse/SourceBrowseView.swift): a source screen (`Route.source(id)`, also opened by genre and search routes) has Popular, Latest and Filter chips (`SourceBrowseModel.Feed`), a search field, and toolbar buttons for display mode, import (local source only) and web view.
- Fact (Verified, Tests/AhogeTests/UpdatesHistoryTests.swift:56-88): `history()` and `resumeChapter` already have repository tests to follow.
- Fact (Verified, git): no app code has changed since the build on the phone (05ea80d), so this feature needs a new xtool build and a Wi-Fi install to try it.

- Q1 Where it lives: a clock button in the source screen's toolbar opens a "History" screen for that source. (rejected: a fourth History chip next to Popular / Latest / Filter)
- Q2 What it shows: the same as the History tab, filtered to that source: last chapter read per manga, newest first, grouped by day, with search, resume, remove and the "downloaded only" setting. (rejected: none offered)
- Q3 Clear history in a source: clears only that source's history; the dialog names the source ("Clear Asura Scans history?"). (rejected: clearing all history)
- Q4 Which sources: every source, including the Local (folder) source. (rejected: none offered)
- Q5 How it is confirmed: repository tests for the per-source list and the per-source clear, next to UpdatesHistoryTests, plus an xtool build installed over Wi-Fi where the user opens a source's history on the phone. (rejected: none offered)

## Request (round 2, 2026-11-22)
in the source only history feature, i wanna override it with the incognito, purpose oif the source only history is to only check history on that source (because i dont want to see that history on my main history section) and only on that source...

- Fact (Verified, Library/LibraryRepository+Reader.swift:25-27): `isIncognito(sourceId:)` is true when global Incognito mode is on (More) or the source is in the per-source incognito list (Extension details, or the Sources list's long-press menu).
- Fact (Verified, LibraryRepository+History.swift:21 and :76, LibraryRepository.swift:295): while incognito applies, Ahoge records no history row, no reading time and no reading progress (last page, read mark, the manga's lastReadAt). AppNavigator.swift:130 also leaves the title out of the saved navigation snapshot.
- Fact (Verified, Features/More/StatisticsView.swift:10): Statistics adds up `timeRead` from the history table, so any history recorded for a source would count there.
- Fact (Verified): ticket 01 (per-source History screen, 764db87) is built and installed on the phone, but it has not been accepted yet.

- Q6 What an incognito source records: history and reading progress as normal (history row, reading time, last page, read marks, lastReadAt); the source is only hidden from the main History tab. (rejected: history only, with progress still not saved)
- Q8 How the main History hides a source: by the current per-source incognito list, at display time, with no schema change. Turning incognito off for a source shows its history in the main History again. (rejected: tagging rows as incognito when recorded)
- Q9 Statistics and the Library "Last read" sort: reading time of incognito sources is left out of Statistics; the Library "Last read" sort still uses them. (rejected: none offered)
- Q7 Global Incognito mode (user answer, round 2): "I wanna add a toggle on this incognito too, idk where to put it thats easier for user to understant that theres 2 types of incognito, source only and the global". Ambiguous; follow-up Q10.

- Q10 The new incognito toggle (answers Q7): a per-source "Incognito for this source" switch at the top of the source's own History screen, worded "Keep this source's history here only. It won't show in the main History." Global "Incognito mode" in More stays as it is (saves nothing) with a clearer footer: "Saves nothing for any source. To keep a source's history to itself, use incognito in that source." The existing per-source switches (Extension details, Sources long-press menu) stay, with the Extension details footer updated to the new behaviour. (rejected: a "save nothing / keep history inside each source" choice inside the global switch)

- Q11 "Clear all history" in the main History: clears only what the main History shows and skips per-source incognito sources; their history is cleared from that source's own History screen. (rejected: clearing every source, including hidden history) — raised by the ticket 02 review.

## Open
