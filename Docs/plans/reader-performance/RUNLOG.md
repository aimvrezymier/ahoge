# Run log: reader-performance

Times are local, `YYYY-MM-DD HH:MM`. One row per stage or ticket attempt.

| Item | Model | Start | End | Minutes | Result | Notes |
|---|---|---|---|---|---|---|
| 01 | sonnet | 2026-11-22 02:44 | 2026-11-22 02:50 | 6 | done | 0 fix rounds. xtool release build exit 0 (218 s, 0 warnings). Tests written, not run (no CI, Q26). Verify partial (no toolchain). Review clean, no weak tests. |
| 02 | sonnet | 2026-11-22 02:50 | 2026-11-22 02:53 | 3 | done | 0 fix rounds. Built together with 03: xtool release build exit 0 (102 s, no warnings). Tests written, not run (Q26). Verify partial (no toolchain). Review clean, no weak tests. |
| 03 | sonnet | 2026-11-22 02:50 | 2026-11-22 02:53 | 3 | done | 0 fix rounds. Built together with 02: xtool release build exit 0 (102 s, no warnings). No tests (per ticket). Verify partial; URL grep pass and every log line read. Review clean. |

## Summary
- Total time:
- Slowest items:
- Escalations:
