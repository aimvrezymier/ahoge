# Plan: reader-performance (logging)

The reader gets an opt-in performance log that survives a crash, so one reading session on the phone shows what causes the stutter and the crashes. Ticket 01 builds the session log store, the Advanced toggle and the shared file. Ticket 02 adds MetricKit reports, always on. Tickets 03–05 add the reader's entries: page loads and decodes, hitches and memory, and main-thread write timings. Only logging is added; no reader behaviour changes. No new dependencies. Tests run in the CI `test` job, as there is no Swift toolchain on this Windows machine.

| # | Ticket | What works after it | Blocked by | Type | Model |
|---|---|---|---|---|---|
| 01 | Session log store, toggle and sharing | Toggle in Advanced; each launch writes a session file; Share logs includes saved sessions; 5 sessions / 5 MB | none | logic | sonnet |
| 02 | MetricKit recorder | Crash, hang and exit-reason reports saved (newest 20), always on, included in Share logs | 01 | logic | sonnet |
| 03 | Page-load logging | Hit / join / decode entries per reader page, with count, times and decodes running; pages named by chapter and number | 01 | logic | sonnet |
| 04 | Hitch and memory monitor | Long frames with context, hitch ms/s while scrolling, memory every 5 s, memory warnings | 01, 03 | logic | sonnet |
| 05 | Write timings | `saveProgress` and `readerMoved` durations | 03, 04 | logic | haiku |

## Requirement coverage
- R1, R2, R3, R4 → 01
- R5, R6, R7, R8 → 04
- R9 → 05
- R10 → 03
- R11 → 02
- R12 → 01 (sessions), 02 (MetricKit reports)
- R13 → 03 (labels), and every ticket's Do-not list
- R14 → every ticket's Do-not list
- R15 → 03, 04, 05 Do-not lists

## Order
01 first. 02 and 03 after 01 (they share no files, so either order). 04 after 03 (it uses `ImageLoader.decodes` and edits `ReaderView` after 03). 05 last (it edits `ReaderModel` after 03 and `ReaderView` after 04).

Branch `yaaw/reader-performance` from `main`.
