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

## Open
