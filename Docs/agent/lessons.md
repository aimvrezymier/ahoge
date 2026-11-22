# Project lessons

Approved lessons for this project only. Each is a rule plus why. Added by Retro, only with the user's approval.

<!-- Format:
- <rule> — why: <reason> (YYYY-MM-DD)
-->

- "Push", "update" or "install" means getting it onto the phone over Wi-Fi: xtool install for the app, the local Wi-Fi repository for extensions. Push to GitHub only when the user names GitHub, origin or the repo branch. (why: corrected 3 times, in reader-chapter-skip, reader-performance and asura-cloudflare-chapters, where "push the update" meant the phone and a GitHub push was started) (2026-11-22)
- Pref keys publish no change, so a SwiftUI control bound to one needs a @State mirror that the setter also updates. (why: in source-history ticket 03 a switch reading the preference directly would not redraw after a tap, as Key.set in Preferences.swift:21 only writes UserDefaults) (2026-11-22)
- Swift tests cannot run locally (reader-performance Q26), so logic tickets report "tests written, not run" in place of RED and MUTATIONS. Check SQL in `python -I` with sqlite3, and check other logic by tracing the code. (why: the implement skill sends a logic ticket without RED back for a fix round, which cannot be met here; every source-history logic ticket skipped it) (2026-11-22)
- Restart the usbmux relay before every xtool install: kill old socat processes, then start Scripts/wsl-usbmux.sh, as push-to-phone.sh does. (why: in source-history 2 Wi-Fi installs found no phone on a stale relay, and 1 restart fixed it) (2026-11-22)
