# Run log: main-thread-blocking

Times are local, `YYYY-MM-DD HH:MM`. One row per stage or ticket attempt.

| Item | Model | Start | End | Minutes | Result | Notes |
|---|---|---|---|---|---|---|
| plan | opus | 2026-11-24 | | | approved | readiness: 01 ready r1, 02 ready r2, 03 ready r2, 04 and 05 fixed after r3 (not re-checked) |
| 01 | haiku | 2026-11-24 17:59 | 2026-11-24 18:02 | 3 | done | 0 fix rounds; xtool release build exit 0; verify partial (Swift tests not runnable here); review clean; weak test: testBuildTimingIsRecorded passes on the .zero placeholder |
| 02 | sonnet | 2026-11-24 18:02 | 2026-11-24 18:06 | 4 | done | 0 fix rounds; built together with 04 (xtool release exit 0; new warnings only Sendable captures in JSHost 96/97/126); verify partial (Swift tests not runnable here); review clean |
| 04 | sonnet | 2026-11-24 18:02 | 2026-11-24 18:06 | 4 | done | 0 fix rounds; built together with 02 (xtool release exit 0, no new warnings in its files); verify partial (Swift tests not runnable here); review clean; LibrarySnapshot nested in LibraryRepository (same behaviour) |
| 03 | sonnet | 2026-11-24 18:06 | 2026-11-24 18:10 | 4 | done | 0 fix rounds; built together with 05 (xtool release exit 0, no warnings in its files); verify partial (Swift tests not runnable here); review clean; medium note from verify: a joining caller can be resumed before the creator applies preferences, so its first call may run without saved prefs |
| 05 | haiku | 2026-11-24 18:06 | 2026-11-24 18:09 | 3 | done | 0 fix rounds; built together with 03 (xtool release exit 0, no warnings in its files); verify partial (Swift tests not runnable here); review clean |

## Summary
- Total time: 12 minutes (2026-11-24 17:59 to 2026-11-24 18:11)
- Slowest items: 02 and 04 (run together), then 03 and 05 (run together); each pair took a few minutes, mostly review
- Escalations: none; 0 fix rounds on every ticket
- Final review (opus): 0 high, 2 medium (joiner can get a source before prefs are applied; a build that never ends blocks that source until reset), 1 low (`LibraryRepository.open()` now unused); weak tests: testBuildRunsOffTheCallersThread, testBuildTimingIsRecorded, testATimedOutSourceIsReplacedOnItsNextUse
