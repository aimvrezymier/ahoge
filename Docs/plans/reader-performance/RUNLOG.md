# Run log: reader-performance

Times are local, `YYYY-MM-DD HH:MM`. One row per stage or ticket attempt.

| Item | Model | Start | End | Minutes | Result | Notes |
|---|---|---|---|---|---|---|
| 01 | sonnet | 2026-11-22 02:44 | 2026-11-22 02:50 | 6 | done | 0 fix rounds. xtool release build exit 0 (218 s, 0 warnings). Tests written, not run (no CI, Q26). Verify partial (no toolchain). Review clean, no weak tests. |
| 02 | sonnet | 2026-11-22 02:50 | 2026-11-22 02:53 | 3 | done | 0 fix rounds. Built together with 03: xtool release build exit 0 (102 s, no warnings). Tests written, not run (Q26). Verify partial (no toolchain). Review clean, no weak tests. |
| 03 | sonnet | 2026-11-22 02:50 | 2026-11-22 02:53 | 3 | done | 0 fix rounds. Built together with 02: xtool release build exit 0 (102 s, no warnings). No tests (per ticket). Verify partial; URL grep pass and every log line read. Review clean. |
| 04 | sonnet | 2026-11-22 02:53 | 2026-11-22 02:56 | 3 | done | 0 fix rounds. xtool release build exit 0 (97 s, no warnings). Tests written, not run (Q26); verifier ran a JS port of HitchMeter against all 5 test examples, all match. Review: 1 low weak test (HitchMeterTests:55 and :69 can't tell window-length vs fixed 1 s divisor, under 1% apart). Note: a skipped frame (bad interval) doesn't close the window. |
| 05 | haiku | 2026-11-22 02:56 | 2026-11-22 02:58 | 2 | done | 0 fix rounds. xtool release build of all 5 tickets exit 0 (89 s, no warnings). No tests (per ticket). Verify partial (no toolchain). Review clean. |

| 06 | opus | 2026-11-22 17:39 | 2026-11-22 17:39 | - | done | xtool release build exit 0 (78 s, no warnings in changed files). ShownPagesTests written, not run (Q26). |

## Summary
- Total time:
- Slowest items:
- Escalations:
