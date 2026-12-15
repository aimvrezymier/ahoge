# 02 — Keep the page window right under fast scrolling, tall pages and closing

- **Status:** todo
- **Blocked by:** 01
- **Change type:** logic
- **Model:** opus  <!-- cancellation and shared state across two actors; none of it can be run here -->

## Goal
The nearest page is not held up by downloads of passed pages, tall pages are not decoded over and over, and a closed reader never touches the open one's window. These are the findings of ticket 01's final review.

## Files
- modify: `Ahoge/Features/Reader/ReaderModel.swift`, `Ahoge/Features/Reader/PreloadWindow.swift`
- modify: `Ahoge/Features/Reader/ReaderView.swift` (close hook only), `Ahoge/Features/Reader/ReaderPageView.swift` (cancelled load only)
- modify: `Ahoge/Services/ImageLoader.swift`, `Ahoge/Services/PrefetchLimiter.swift`
- modify: `Tests/AhogeTests/PreloadWindowTests.swift`, `Tests/AhogeTests/ImageLoaderTests.swift`, `Tests/AhogeTests/PrefetchLimiterTests.swift`, `Tests/AhogeTests/ReaderModelTests.swift`

## Steps
1. **Closed reader.** `loadNext` holds the model weakly while it waits. Add `close()`, called when the reader is really dismissed (not when a sheet covers it or the app goes to the background): it bumps `generation`, cancels the preload task and blocks later updates. Waiting jobs in `PrefetchLimiter` carry the owner's id, and `cancelAll(owner:)` drops only that reader's. A memory warning still drops all.
2. **Passed downloads.** When the window is set, cancel running reader downloads whose page has left it. Covers are never cancelled, nor is a page the new window keeps. A page still on screen whose load was cancelled this way loads again and does not show "Couldn't load page".
3. **Tall pages.** Decode ahead only while the estimated decoded size of the current page and the pages ahead of it fits 64 MiB, from the known page sizes. Other pages are only downloaded. A page of unknown size is downloaded first, then decoded on a later update. Moving between slices of one page, with nothing else changed, does not update the window.
4. **Repeated fetches.** A page already fetched in this window is not preloaded again, even when its bytes did not fit the store. File pages of known size are skipped. When the store is full, the page farthest from the current one makes room for a nearer one.
5. **Window position.** Remember the last window position and use it when `loadNext` adds a chapter, so the window does not move back from the end card.
6. **Opening near the end.** `open` runs the same "load the next chapter" check as `positionChanged`.
7. The limiter tests compare jobs that start together without assuming their order.

## Tests
- A closed reader's late chapter does not change another reader's window or drop its waiting jobs.
- A download that leaves the window is cancelled, one that stays is not, and a cover is not.
- Two tall pages that do not fit the budget are downloaded but not decoded; two normal pages are decoded.
- A page that did not fit the store is requested once while it stays in the window; a nearer page replaces the farthest one.
- Opening on the last page loads the next chapter.

## Done when
- [ ] `Scripts/test-on-phone.sh --compile` exits 0, run in WSL from a login shell
- [ ] `xtool dev build -c release` exits 0 with no new warnings in the changed files

The tests are written, not run, until the push to GitHub (DECISIONS.md Q7).

## User checks
Those of ticket 01, plus: scroll very fast through 20 or more pages and stop; the page you stop on loads first.

## Do not
- Add dependencies or disk storage, or raise the 96 MiB decoded limit or the 64 MiB byte limit.
- Remove sections above the current one.
- Change the setting or its range.
