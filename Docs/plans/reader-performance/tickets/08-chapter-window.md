# 08 — Three-chapter window, trimmed at rest

- **Status:** ready
- **Blocked by:** 07
- **Change type:** logic
- **Model:** opus

## Goal
The reader holds at most the previous, current and next chapters (Mihon's ViewerChapters). Chapters further back are dropped, and the reader stays on the same page.

## Why
`sections` only grows (771 items after 5 chapters in the 2026-11-21 log), so the per-item part of each page turn and the view state behind it grow without limit. Dropping chapters while the strip moved is what caused the chapter skip fixed in `reader-chapter-skip` 01: the ScrollView keeps its offset mid-scroll and doesn't re-anchor to `scrollPosition(id:)`. Position was already tracked by item ID then, so ID re-anchoring alone isn't the fix.

## Steps
1. Trim sections more than one before the current chapter only when the strip is at rest: in paged mode right after a page change lands (the snap is done), in webtoon mode when scrolling stops (`onScrollPhaseChange` behind `#available(iOS 18, *)`, otherwise the end of `StripScroll` movement).
2. Replace `sections` and set `position` to the same item ID in one transaction.
3. Keep `cancelPrefetchesBehind` for chapters dropped.
4. Turn `testChaptersAboveStayLoadedWhileReadingOn` into a test that the window holds three chapters and keeps `position`.

## Done when
- [ ] `xtool dev build -c release` in WSL exits 0.
- [ ] Tests written, not run (Q26).

## User checks
- Paged: read across three chapters; the page never jumps and memory stays flat after the third chapter.
- Webtoon: the reader-chapter-skip check (keep flinging down while the next chapter loads); you stay in the chapter you scrolled into.
