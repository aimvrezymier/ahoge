# State: source-history

- **Lane:** fast
- **Stage:** done
- **Branch:** yaaw/source-history
- **Base:** main

## Gates
A gate is passed only when its line is ticked with a date. Fast lane marks spec and plan as `n/a (fast lane)`.

- [x] interrogate approved: 2026-11-22 (round 2)
- [x] spec approved: n/a (fast lane)
- [x] plan approved: n/a (fast lane)
- [x] verify accepted by user: 2026-11-22
- [x] retro done: 2026-11-22

## Log
<!-- - YYYY-MM-DD HH:MM: <event> -->
- 2026-11-22 21:42: feature created; fast lane and slug approved by user (History section inside one source, filtering the existing history by sourceId; lane to recheck once the source screen is read). Queued after asura-cloudflare-chapters
- 2026-11-22 22:34: interrogate approved by user (Q1-Q5: toolbar clock button opens the History screen filtered to the source, per-source clear, every source, repository tests + phone check); stage → plan (fast lane)
- 2026-11-22 22:36: ticket 01 approved by user ("Yes, build it"); stage → implement. asura-cloudflare-chapters docs fast-forwarded into local main and its branch deleted; yaaw/source-history created from main. reconcile: OK (no done tickets)
- 2026-11-22 22:49: ticket 01 done; build exit 0, 0 warnings in changed files; review clean; verify partial (tests not runnable); stage → verify
- 2026-11-22 22:52: 764db87 build installed on the phone over Wi-Fi (xtool install --network, 26 s, Successfully installed) after restarting a stale usbmux relay; relay stopped. Waiting for the user checks
- 2026-11-22 22:58: correction: built source history as a plain filter, with incognito sources recording nothing → user wants incognito sources to keep their history, shown only in that source's History and hidden from the main History tab. Interrogate reopened (round 2); ticket 01 stays done
- 2026-11-22 23:00: interrogate round 2 approved by user (Q6-Q10, incognito sources); stage → plan (fast lane)
- 2026-11-22 23:02: tickets 02 and 03 approved by user ("Yes, build both"), including the "Nothing read from this source yet." line; stage → implement
- 2026-11-22 23:13: ticket 03 deviation: Done-when grep also matched 3 comments outside Files. 2 are stale since ticket 02 (SourcesView.swift:150, LibraryRepository+Reader.swift:24); ticket amended to fix them and narrow the grep; Preferences.swift:140 is correct and stays
- 2026-11-22 23:19: ticket 03 fix round 1 (review): Privacy footer moved under Incognito mode by giving it its own section. My second fix (switch reads UserDefaults live) would not redraw, as Key.set publishes nothing (dev agent caught it); reverted in fix round 2
- 2026-11-22 23:26: tickets 02-03 done; af1d783 build installed on the phone over Wi-Fi (19 s, Successfully installed); relay stopped; stage → verify. Open for the user: Q11 (main Clear all history and hidden incognito sources)
- 2026-11-22 23:28: ticket 04 approved by user ("build it"); stage → implement
- 2026-11-22 23:33: ticket 04 done; 4f19585 build installed on the phone over Wi-Fi (20 s, Successfully installed); relay stopped; stage → verify (tickets 01-04)
- 2026-11-22 23:36: verify accepted by user ("the ahoge is acccepted", tickets 01-04); stage → retro
- 2026-11-22 23:44: retro done (joint with the other feature): L5-L7 saved to Docs/agent/lessons.md; L1-L4 saved to yaaw (0.1.13); stage → done
