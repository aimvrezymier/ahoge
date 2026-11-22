# 03 — Incognito switch on a source's History, and clearer wording

- **Status:** todo
- **Blocked by:** 02
- **Change type:** visual
- **Model:** haiku

## Goal
A source's History screen has an "Incognito for this source" switch at the top, and the wording of both incognito switches makes the two kinds clear.

## Files
- modify: `Ahoge/Features/History/HistoryView.swift`
- modify: `Ahoge/Features/More/MoreView.swift`
- modify: `Ahoge/Features/Browse/ExtensionDetailsView.swift`

## Interfaces
```swift
// HistoryView.swift (from ticket 01): init(sourceId: String? = nil); `content` is the List; reload() reloads entries.
// Pref.incognitoSources: Key<[String]>  (App/Preferences.swift:143); read with .value(), write with .set(_:)
// Same write pattern as ExtensionDetailsView.setIncognito (ExtensionDetailsView.swift:111-117):
//   var ids = Pref.incognitoSources.value(); ids.removeAll { $0 == id }; if on { ids.append(id) }; Pref.incognitoSources.set(ids)
```

## Steps
1. **HistoryView.** Only when `sourceId != nil`: add `@State private var incognito = false`, set it in the existing `.onAppear` from `Pref.incognitoSources.value().contains(sourceId)`, and put a first `Section` at the top of the `List`, before the day groups:
   ```swift
   Section {
       Toggle(isOn: Binding(get: { incognito }, set: { setIncognito($0) })) {
           Label("Incognito for this source", systemImage: "eyeglasses")
       }
   } footer: {
       Text("Keep this source's history here only. It won't show in the main History.")
   }
   .themedRows(plain: true)
   ```
   Add `private func setIncognito(_ on: Bool)` using the write pattern in Interfaces with `sourceId`. The History tab (`sourceId == nil`) shows no switch. The "Nothing read recently" empty overlay must not cover the switch: show it only when `entries.isEmpty` and `sourceId == nil`; for a source with no entries, show the switch section and below it `Text("Nothing read from this source yet.").foregroundStyle(.secondary)` as a plain row.
2. **MoreView.** Give the `Section("Privacy")` (MoreView.swift:122) a footer: `Text("Saves nothing for any source. To keep a source's history to itself, use incognito in that source.")`. Keep the section title.
3. **ExtensionDetailsView.** Change the footer at ExtensionDetailsView.swift:68 from "Reading this source saves no progress or history." to "Keep this source's history in the source only. It won't show in the main History."
4. Run the Done-when command.

## Done when
- [ ] `wsl -d Ubuntu-24.04 --cd /mnt/c/Users/keean/Desktop/QuackyDev/projects/ahoge -- bash -lc "xtool dev build -c release"` exits 0, with no new warnings in the changed files. From Git Bash, prefix it with `MSYS_NO_PATHCONV=1`.
- [ ] `grep -rn "saves no progress or history" Ahoge` prints nothing.

## User checks
- Open a source → clock button. The "Incognito for this source" switch is at the top with its footer. Turn it on, go back to the Sources list: the source shows the incognito glasses icon.
- More → Privacy: the footer under Incognito mode explains the two kinds.
- A source with no history shows the switch and "Nothing read from this source yet."

## Do not
- Add dependencies.
- Touch files not listed above.
- Change any save or filter logic (ticket 02 owns it).

## Context
Settled (Docs/plans/source-history/DECISIONS.md, approved 2026-11-22):
- Q10: a per-source "Incognito for this source" switch at the top of the source's own History screen, worded "Keep this source's history here only. It won't show in the main History." Global "Incognito mode" in More stays as it is, with a clearer footer: "Saves nothing for any source. To keep a source's history to itself, use incognito in that source." The existing per-source switches (Extension details, Sources long-press menu) stay, with the Extension details footer updated to the new behaviour.
