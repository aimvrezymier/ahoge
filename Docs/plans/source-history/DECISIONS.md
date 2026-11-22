# Decisions: source-history

## Request
i want to add a new feature adding a history on each sources, eg, asurascans, then there should be a history section too, only on that source.. is that possible?

## Settled
- Fact (Verified, Ahoge/Features/History/HistoryView.swift): the global History tab shows the last chapter read of each manga, newest first, grouped by day. It has search, a resume button, remove per chapter or per manga, "Clear history" for everything, and it respects the "downloaded only" setting.
- Fact (Verified, Ahoge/Library/LibraryRepository+History.swift:38-62): `history()` groups the `history` table by `mangaKey` and returns `HistoryEntry(manga, chapter, lastRead)`. `LibraryManga` has `sourceId` (LibraryRepository.swift:65), so a per-source list is a filter on the existing data with no schema change. `clearHistory()` deletes every row, and there is no per-source clear yet.
- Fact (Verified, Ahoge/Features/Browse/SourceBrowseView.swift): a source screen (`Route.source(id)`, also opened by genre and search routes) has Popular, Latest and Filter chips (`SourceBrowseModel.Feed`), a search field, and toolbar buttons for display mode, import (local source only) and web view.
- Fact (Verified, Tests/AhogeTests/UpdatesHistoryTests.swift:56-88): `history()` and `resumeChapter` already have repository tests to follow.
- Fact (Verified, git): no app code has changed since the build on the phone (05ea80d), so this feature needs a new xtool build and a Wi-Fi install to try it.

## Open
- Q1 Where the source's history lives (asked in round 1)
- Q2 What it shows and does (asked in round 1)
- Q3 Clear history in a source (asked in round 1)
- Q4 Which sources get it (asked in round 1)
- Q5 How it is confirmed (asked in round 1)
