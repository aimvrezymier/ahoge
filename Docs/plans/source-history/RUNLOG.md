# Run log: source-history

Times are local, `YYYY-MM-DD HH:MM`. One row per stage or ticket attempt.

| Item | Model | Start | End | Minutes | Result | Notes |
|---|---|---|---|---|---|---|
| 01 | sonnet | 2026-11-22 22:36 | 2026-11-22 22:49 | 13 | done | 0 fix rounds. xtool release build exit 0; forced recompile shows 0 warnings in changed files. Test written, not run (no XCTest runner, reader-performance Q26), so no RED or mutations. Verify partial (probes by reading all pass). Review clean, no weak tests. |
| 02 | sonnet | 2026-11-22 23:02 | 2026-11-22 23:09 | 7 | done | 0 fix rounds; forced rebuild exit 0, 0 warnings in changed files; tests written, not run (Q26). Ticket named the wrong file for one kept test (fixed in the ticket). Review: 1 medium (main "Clear all history" also deletes hidden incognito-source history; for the user to decide), 1 low (backups now include incognito-source history, as Q6 implies). No weak tests. Verify partial (probes by trace). |
| 03 | haiku | 2026-11-22 23:09 | 2026-11-22 23:25 | 16 | done | 1 deviation (Done-when grep too broad; ticket amended: 2 stale comments fixed, grep narrowed). 2 fix rounds: review medium (Privacy footer sat under the Lock picker; Incognito now has its own section); my live-read switch fix would not redraw (Key.set publishes nothing), reverted. Build exit 0, 0 warnings in changed files. Review low left open: search/downloaded-only empty overlay can cover the switch. Verify partial (no screenshots on Windows). |
| 04 | haiku | 2026-11-22 23:28 | 2026-11-22 23:33 | 5 | done | 0 fix rounds; build exit 0, 0 warnings in changed files; SQL checked in SQLite by me and the verifier (hidden source kept, others cleared, empty list clears all); test written, not run. Review clean, no weak tests. |

## Summary
- Total time: 13 min for implement, 2026-11-22 22:36 to 2026-11-22 22:49
- Slowest items: 01 (only ticket); most of it was two xtool builds (387 s by the dev agent, then a forced recompile).
- Escalations: none.
