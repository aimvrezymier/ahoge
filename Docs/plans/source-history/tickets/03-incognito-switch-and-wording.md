# 03 — Incognito switch on a source's History, and clearer wording

- **Status:** done
- **Blocked by:** 02
- **Change type:** visual
- **Model:** haiku

## Goal
A source's History screen has an "Incognito for this source" switch at the top, and the wording of both incognito switches makes the two kinds clear.

## Files
- modify: `Ahoge/Features/History/HistoryView.swift`
- modify: `Ahoge/Features/More/MoreView.swift`
- modify: `Ahoge/Features/Browse/ExtensionDetailsView.swift`
- modify: `Ahoge/Features/Browse/SourcesView.swift` (one comment line)
- modify: `Ahoge/Library/LibraryRepository+Reader.swift` (one comment line)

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
4. **Stale comments** (added after the first build: since ticket 02 they describe the old behaviour). Change only these comment lines:
   - `SourcesView.swift:150` → `/// Per-source incognito: the source keeps its history, but stays out of the main History and Statistics.`
   - `LibraryRepository+Reader.swift:24` → `/// Incognito: the global switch, or this source's own. Only used to leave the title out of the saved navigation snapshot.`
   - Leave `Preferences.swift:140` as it is: it describes global Incognito mode, which still saves nothing.
5. Run the Done-when commands.

## Done when
- [x] `wsl -d Ubuntu-24.04 --cd /mnt/c/Users/keean/Desktop/QuackyDev/projects/ahoge -- bash -lc "xtool dev build -c release"` exits 0, with no new warnings in the changed files. From Git Bash, prefix it with `MSYS_NO_PATHCONV=1`.
- [x] `grep -rn "saves no progress or history" Ahoge/Features Ahoge/Library` prints nothing. (Narrowed after the first build: `Ahoge/App/Preferences.swift:140` correctly keeps the phrase for global Incognito mode.)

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
