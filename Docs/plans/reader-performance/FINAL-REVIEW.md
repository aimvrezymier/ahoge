# Final review: reader-performance

2026-11-22, opus, range main...yaaw/reader-performance (d700cbe..47bd00b). Verdict: findings. Each high finding is a decision for the user: fix now as a new ticket, or accept.

## High
1. PerfLog.swift `append`: when the current session alone reaches the 5 MB cap, logging stops for the rest of the launch with no marker. Estimated volume is 2–3 MB per hour of webtoon reading, so a session of 2+ hours loses its end, the part before a crash. Fix: keep the newest data (continuation file or trimming the start) and write a `[perflog] cap reached` line. (Inferred)

## Medium
2. ImageLoader `decodeCounts` grows on every miss even with logging off, covers included, and is never cleared. This breaks R15 and adds to the memory being measured. Fix: count only when `label != nil && PerfLog.shared.isEnabled`, or clear it when the monitor stops. (Verified)
3. `DecodeCounter.begin()` runs before the fetch, so "running" and "decodes" count network waits as decodes. This blurs S2 (CPU contention) against slow network. Fix: count around `Self.decode` / `Self.slices` only. (Verified)
4. Most reader cache hits are never logged: `ReaderPageView.init` and `.onAppear` fill the image from the cache and the `.task` returns early. The hit/miss ratio used to judge S3 would be wrong. Fix: log `hit <label>` in those paths when logging is on. (Verified; this goes beyond decision Q24, which accepted that the first-frame read is not logged.)
5. The display link has no `preferredFrameRateRange` and there is no `CADisableMinimumFrameDurationOnPhone`, so it may run at 60 Hz while scrolling runs at 120 Hz. Stalls under about 33 ms are then missed and ms/s comes out low. Fix: add the Info key, set a 80–120 Hz range and log the measured interval. (Inferred)

## Low
6. Label strings are built on every body evaluation and prefetch even when logging is off (R15). (Verified)
7. MetricKit's newest-20 cap counts daily metrics and crash/hang diagnostics together, so metrics can push diagnostics out. (Inferred)

## Weak tests
- `PerfLogTests.testSizeCapDeletesOldestFirst` can't tell "delete oldest" from "delete any other", and doesn't cover the current session alone passing the cap (finding 1).
- No test covers `AppLog.exportFile` (the PRD's named seam); only `exportText` is tested.
- From ticket 04's review: `HitchMeterTests:55` and `:69` can't tell a window-length divisor from a fixed 1 s one (under 1% apart).
