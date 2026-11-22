# 07 — Page turns don't rebuild the reader

- **Status:** ready
- **Blocked by:** 06
- **Change type:** logic
- **Model:** opus

## Goal
Turning a page re-runs only the pager and the small views that show the page number and slider, not the whole `ReaderView` body.

## Why
The 2026-11-21 log has one long frame per page turn: about 34 ms plus about 0.09 ms per loaded item (50 ms at 171 items, 100–130 ms at 771). `positionChanged` sets `currentChapter` and `currentPage` on the `ReaderModel` that `ReaderView` observes as a whole, so each page turn re-runs the whole body, including `ForEach(model.items)` and new closures for every visible page. `.onChange(of: model.currentPage)` then sets `sliderPage`, which causes a second pass.

## Steps
1. Move `pager(_:)`, the webtoon strip and `item(for:paged:)` into a view of their own that takes `items`, the position binding and the per-page settings as values, so it doesn't depend on `currentPage`, `currentChapter` or `sliderPage`.
2. Move the page number, slider and overlay that follow `currentPage` into their own views.
3. Find out how far `ObservableObject` invalidation still reaches after the split (iOS 17 target). If it still re-runs the pager, split the published state or move to `@Observable` (check the docs first).

## Done when
- [ ] `xtool dev build -c release` in WSL exits 0.
- [ ] `ReaderModelTests` unchanged.

## User checks
- With logging on, read 30 pages: the page-turn hitch is well under the 50 ms at the start of the 2026-11-21 log.
