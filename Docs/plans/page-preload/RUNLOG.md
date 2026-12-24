# Run log: page-preload

Times are local, `YYYY-MM-DD HH:MM`. One row per stage or ticket attempt.

| Item | Model | Start | End | Minutes | Result | Notes |
|---|---|---|---|---|---|---|
| 01 | sonnet | 2026-12-16 01:26 | 2026-12-16 01:42 | 16 | done | 1 fix round: a failed next chapter stopped preloading, and visible pages fell outside the window on cellular. App and tests compile, release build exit 0, no warnings in changed files. Verify partial (Swift tests not run; 7 window probes passed). Open low finding: full-width decodes outside the reader are noted until a reader opens or closes |
| 02 | opus | 2026-12-16 01:46 | 2026-12-16 02:05 | 19 | done | 1 fix round: 2 weak tests, a lost preload after scrolling away and back, a list only tests used. App and tests compile, release build exit 0, no warnings in changed files. Swift tests not run. The fix round was checked by the orchestrator, with no second review. Accepted low finding: a download can start just after its page was passed. Test gap: the loop that turns the plan into jobs |

## Summary
- Total time: 39 min (tickets 01 and 02, including the wait for approval between them)
- Slowest items: 02
- Escalations: none
- Final review (opus): 0 high, 4 medium, 3 low; ticket 02 fixes them
