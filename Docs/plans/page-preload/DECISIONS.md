# Decisions: page-preload

## Request
When the user scrolls fast, the next pages are not loaded and they have to wait. Preload a controlled number of pages, continuously: with 5 preloaded, reading one page loads the next one straight away, not after all 5 are read. The number is set by the user in settings, "3-10 atleast".

## Settled
- Q1 What is preloaded: a rolling window of pages ahead of the current one, topped up on every move. (rejected: preloading the whole chapter)
- Q2 How many: the user chooses in settings, 3 to 10.
- Q3 Lane and slug: fast lane, `page-preload`.
- Behaviour, approved with round 1:
  - count real pages, not slices of a tall page
  - the nearest page loads first, and waiting pages already passed are dropped
  - 3 preloads at once instead of 2
  - pages more than 3 behind the current one leave memory
  - preloading starts as soon as the chapter opens
- Fact (Verified, ReaderModel.swift:190-197): on every position change the next 5 scroll items are queued, or 1 on cellular with "Preload only on Wi-Fi" on. In webtoon mode a tall page is several items, so 5 items can be fewer than 5 pages.
- Fact (Verified, PrefetchLimiter.swift:27-46): 2 jobs at once, first in, first out. Waiting jobs of passed pages in the same chapter are never dropped.
- Fact (Verified, ReaderModel.swift:280-293): `cancelPrefetchesBehind` uses page keys, but webtoon jobs are queued under slice keys, so it drops nothing in webtoon mode.
- Fact (Verified, ReaderModel.swift:110-139, 178-179 and ReaderView.swift:141-144): `open` sets the position while `ready` is false, `positionChanged` returns early when not ready, and nothing queues preloads when `ready` turns true.
- Fact (Inferred, from the line above): nothing is preloaded until the first scroll or page turn.
- Fact (Verified, ImageLoader.swift:12): decoded images share a 96 MiB cache. Reader-performance measured a full webtoon slice at about 19-21 MiB, so 10 decoded pages may not fit.
- Fact (Verified, ImageLoader.swift:95-97): downloaded bytes go through `URLCache` (500 MiB on disk). Whether a response is stored depends on the image server's headers.
- Fact (Unknown): whether the user's sources allow their images to be stored. Keeping the window's downloaded bytes in a small memory store of our own removes the dependency.
- Fact (Verified, ReaderPageView.swift:97-106): a page on screen loads directly, not through the preload queue, so it never waits behind preloads.
- Fact (Verified, ReaderModel.swift:199): the next chapter's page list loads when 3 or fewer pages are left, which is less than a window of up to 10.
- Fact (Verified, ReaderSettings.swift readingSection, DownloadSettingsView.swift:26-29): "Preload only on Wi-Fi" is in Reader settings > Reading, and number settings use a `Stepper`.
- Fact (Verified, BackupPreferences.swift, SettingsSearch.swift): a new setting must be added to the backup list and the settings search.
- Q4 Default and cellular: starts at 5, and cellular uses the same number. "Preload only on Wi-Fi" keeps cellular at 1. (rejected: a separate cellular number)
- Q5 Next chapter: the window continues into the next chapter. (rejected: stopping at the chapter's end)
- Q6 Measuring: compare shared "Reader performance logging" logs of a fast scroll through a chapter, before and after. (rejected: by feel) Changed 2026-12-16: the user installed without the before log, so the result is judged by feel plus any after log.
- Q7 Testing and release: build locally and install on the phone for the user to try. Once accepted, merge into main, push to GitHub and run the full tests once. The push is needed because the updater installs GitHub main only. (rejected: CI after every step)
- Downloaded bytes of the window stay in a small memory store, and only the closest pages are decoded. (rejected: new disk storage; decoding the whole window)

## Open
(none)
