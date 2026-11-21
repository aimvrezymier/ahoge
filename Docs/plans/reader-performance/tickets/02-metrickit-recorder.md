# 02 — MetricKit recorder

- **Status:** todo
- **Blocked by:** 01
- **Change type:** logic
- **Model:** sonnet  <!-- MetricKit isn't used in the code yet -->

## Goal
Apple's crash, hang and exit-reason reports (MetricKit) are saved as they arrive, whatever the logging switch says. The newest 20 are kept, and "Share logs" includes them after the reader performance sessions.

## Files
- create: `Ahoge/Services/MetricKitRecorder.swift`
- create: `Tests/AhogeTests/MetricKitRecorderTests.swift`
- modify: `Ahoge/Services/AppLog.swift`
- modify: `Ahoge/App/AppDelegate.swift`
- modify: `Ahoge/Features/More/AdvancedView.swift` (only the Share logs footer text)
- modify: `Tests/AhogeTests/PerfLogTests.swift` (only the `exportText` call, which gains a `reports:` argument)

## Interfaces
```swift
// Ahoge/Services/MetricKitRecorder.swift
import Foundation
import MetricKit

/// Saves MetricKit payloads (crash, hang and exit-reason reports) as JSON files, newest 20 kept.
/// Always on: MetricKit costs nothing until iOS delivers a report.
final class MetricKitRecorder: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MetricKitRecorder(directory: MetricKitRecorder.defaultDirectory())

    /// Application Support/MetricKit (created on first save).
    static func defaultDirectory() -> URL

    init(directory: URL, maxReports: Int = 20)

    /// Subscribes to MetricKit (`MXMetricManager.shared.add(self)`). Call once at launch.
    func start()

    // MXMetricManagerSubscriber
    func didReceive(_ payloads: [MXMetricPayload])      // each saved with kind "metrics"
    func didReceive(_ payloads: [MXDiagnosticPayload])  // each saved with kind "diagnostics"

    /// Writes one report as "report-<yyyyMMdd-HHmmss-SSS>-<first 4 of a UUID>-<kind>.json", then deletes
    /// the oldest reports (by name) beyond `maxReports`. Errors go to AppLog.logger, never thrown.
    func save(_ json: Data, kind: String, at date: Date = Date())

    /// Every saved report, oldest first: file name and JSON text.
    func savedReports() -> [(name: String, text: String)]
}

// Ahoge/Services/AppLog.swift — changed from ticket 01
static func exportText(version: String, recent: [String], sessions: [(name: String, text: String)], reports: [(name: String, text: String)]) -> String
static func exportFile(perfLog: PerfLog = .shared, metricKit: MetricKitRecorder = .shared) throws -> URL

// Ticket 01 interfaces this depends on (exist after 01):
// final class PerfLog: @unchecked Sendable { static let shared; func flush(); func savedSessions() -> [(name: String, text: String)] }
```

## Steps
1. Write the failing tests in `Tests/AhogeTests/MetricKitRecorderTests.swift`, each with its own temporary folder (UUID name, removed in `tearDown`):
   - `testSavesReportJSON`: `save(Data(#"{"a":1}"#.utf8), kind: "diagnostics", at: <fixed date>)`; `savedReports()` has 1 report whose name ends in `-diagnostics.json` and whose text is `{"a":1}`.
   - `testKeepsNewestTwenty`: `maxReports: 20`; save 22 reports with dates 1 s apart, the JSON holding its index (`{"i":0}` … `{"i":21}`); `savedReports()` has 20, the first holding `"i":2` and the last `"i":21`.
   - `testExportTextListsReports`: `AppLog.exportText(version: "1.0", recent: [], sessions: [], reports: [("r.json", "{}")])` contains `"== MetricKit reports =="` after `"== Reader performance sessions =="`, then `"--- r.json ---"` and `"{}"`. With no reports, `"(none)"` follows the MetricKit heading.
2. Update the `exportText` calls in `PerfLogTests.testExportTextListsSessions` to pass `reports: []`. That test has 2 calls (with sessions and with none); both get `reports: []`. Its assertions stay the same.
3. Create `MetricKitRecorder`:
   - A private serial `DispatchQueue(label: "ahoge.metrickit", qos: .utility)` does file work. `save` writes on it synchronously (`queue.sync`), as payloads arrive on a background queue anyway.
   - File names use a `DateFormatter` with `en_US_POSIX`, the UTC time zone and `yyyyMMdd-HHmmss-SSS`, plus `UUID().uuidString.prefix(4).lowercased()`. Order is a plain string sort of names; two reports in the same millisecond may sort either way, which is fine.
   - The folder is created if missing, with `isExcludedFromBackup = true` (`URLResourceValues`), like ticket 01's folder.
   - `savedReports()` runs on the queue (`queue.sync`), reads only `report-*.json` files in plain string order, and skips files it can't read as UTF-8.
   - `didReceive` saves `payload.jsonRepresentation()` for each payload.
   - `start()` calls `MXMetricManager.shared.add(self)` once; a private `started` flag makes later calls do nothing.
Answers for step 3:
- `savedReports()` returns `[]` when the folder doesn't exist yet.
- The file name uses the arrival time (`save`'s default `Date()`), not the payload's own timestamps.
- `started` is a plain `Bool`: `start()` is only called from `didFinishLaunchingWithOptions`, on the main thread.
- The file-name `DateFormatter` is a stored property, used only on the queue.
- Errors use the existing `AppLog.logger` (an OSLog `Logger`): `AppLog.logger.error("MetricKit save failed: \(error.localizedDescription, privacy: .public)")`.
- Report text is trimmed of trailing `"\n"` characters only, as ticket 01 does for sessions.

4. `AppLog.exportText`: the reports become a fourth block, after the sessions block, joined the same way as ticket 01's blocks (`"\n\n"`): `"== MetricKit reports =="` then, on following lines, for each report `"--- \(name) ---"` and its text with trailing newlines trimmed; or `"(none)"`. `exportFile` passes `reports: metricKit.savedReports()`.
5. `AppDelegate.application(_:didFinishLaunchingWithOptions:)`: ticket 01 added `PerfLog.shared.log("app", "launch")` there. Add `MetricKitRecorder.shared.start()` as the first statement, before `BackgroundRefresh.register()`.
6. `AdvancedView`: change the Share logs footer's default text to "The last 500 lines Ahoge logged since it opened, saved reader performance sessions and Apple's crash and hang reports. They can name the titles and sources you used." Nothing else in that file changes.
7. `Ahoge/App/AppServices.swift:83` (`DatabaseErrorView`) calls `AppLog.exportFile()` and compiles unchanged through the default arguments; it is not edited. Its synchronous export, now also reading up to 20 report files, stays on the main thread: it is the error screen, and the same exception as ticket 01 applies.

## Process
- Branch `yaaw/reader-performance`, local only: nothing is pushed and CI is not used (user decision, 2026-11-22). The implementer only edits the files in Files, then stops and reports. The orchestrator commits the ticket as one commit `NN: <subject>`, builds it locally with xtool and installs it on the phone over Wi-Fi when the phone is reachable.
- There is no Swift toolchain on this machine. The "fails before the change" evidence is a short explanation of why the new tests can't pass without the change (a missing type, a wrong output). No red commit is pushed.
- The deployment target is iOS 17.0 (project.yml), so `Duration`, `ContinuousClock` and `MainActor.assumeIsolated` need no `@available` guard.
- Swift 5 language mode in both builds (project.yml `SWIFT_VERSION: "5.0"`, Package.swift `.swiftLanguageMode(.v5)`). Warnings are not errors and are not checked by Done when; avoid adding them. Tests use XCTest with `@testable import Ahoge`. New files under `Ahoge/` are picked up by XcodeGen (CI generates the project from project.yml) and by xtool (Package.swift has only the app target). New files under `Tests/AhogeTests/` are picked up by XcodeGen only: tests compile and run only in the iOS CI job. No project file is edited.

## Done when
- [ ] Before the change, the new tests fail because `MetricKitRecorder` and the `reports:` argument don't exist (explained in the report; no local Swift toolchain).
- [ ] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [ ] New or changed tests are written but not run: xtool builds only the app target and CI is not used. Their correctness rests on review.
- [ ] (run by the implementer before the commit) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- Share logs shows a "== MetricKit reports ==" section, with "(none)" until iOS delivers a report.
- After a crash or hang, a report appears there on a later launch. iOS may take time to deliver it, and it is not known yet whether it delivers to xtool builds at all.

## Do not
- Add dependencies.
- Touch files not listed above.
- Make the recorder depend on the `readerPerfLogging` switch (it is always on, per R11).
- Send reports anywhere; they only go into the shared file.
- Use `pastDiagnosticPayloads` or other MetricKit APIs not named here.

## Context
PRD requirements this ticket delivers:
- R11. A MetricKit subscriber is always on, whatever the toggle says, and saves each crash, hang and exit-reason payload it receives.
- R12 (reports part). Share logs: today's last 500 lines, then each saved session, then the MetricKit payloads as JSON.
- R14. No new dependency, and nothing is sent off the phone.

Decision Q23: keep the newest 20 reports in their own folder, oldest deleted first, apart from the session files.

Facts:
- Verified (RESEARCH.md B4, Apple MXMetricManager docs): metric reports arrive at most once a day, covering the previous 24 hours. Diagnostic reports (crash, hang) arrive immediately on iOS 15+. Reports start collecting after the first call to `MXMetricManager.shared`.
- Exit reasons (including memory-limit exits) are in `MXMetricPayload.applicationExitMetrics`; saving the payload's `jsonRepresentation()` keeps them.
- Unknown: whether MetricKit delivers to an xtool-signed build. The user's first logged session will show it.
