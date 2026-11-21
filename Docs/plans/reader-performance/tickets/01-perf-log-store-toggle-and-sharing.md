# 01 — Session log store, toggle and sharing

- **Status:** done
- **Blocked by:** none
- **Change type:** logic
- **Model:** sonnet  <!-- background file writing with size and count limits that must hold across launches -->

## Goal
With "Reader performance logging" on in Advanced, each app launch writes its own session file that survives a crash, and "Share logs" includes the saved sessions. At most 5 sessions and 5 MB are kept. Nothing else logs yet. Later tickets write through `PerfLog.shared.log`.

## Files
- create: `Ahoge/Services/PerfLog.swift`
- create: `Tests/AhogeTests/PerfLogTests.swift`
- modify: `Ahoge/App/Preferences.swift`
- modify: `Ahoge/Services/AppLog.swift`
- modify: `Ahoge/Features/More/AdvancedView.swift`
- modify: `Ahoge/Features/More/SettingsSearch.swift`
- modify: `Ahoge/App/AppDelegate.swift`

## Interfaces
```swift
// Ahoge/App/Preferences.swift, under "// MARK: Advanced", after customUserAgent.
// Not added to Pref.backupNames (a diagnostic switch, not a reading setting).
/// Reader performance entries written to files kept across launches (Advanced). Not backed up.
static let readerPerfLogging = Key("advanced.readerPerfLogging", false)

// Ahoge/Services/PerfLog.swift
import Foundation

/// Reader performance log: one file per app launch, kept across launches so the session that
/// crashed can still be shared. Entries are appended on a serial background queue.
final class PerfLog: @unchecked Sendable {
    static let shared = PerfLog(directory: PerfLog.defaultDirectory(), isEnabled: { Pref.readerPerfLogging.value() })

    /// Application Support/PerfLogs (created on first write).
    static func defaultDirectory() -> URL

    /// "Ahoge <AppInfo.version>, <machine e.g. iPhone16,2>, <ProcessInfo.processInfo.operatingSystemVersionString>".
    /// Safe on any thread: it uses no UIKit.
    static func defaultHeader() -> String

    /// Milliseconds with one decimal, e.g. "12.3", for log entries.
    static func ms(_ duration: Duration) -> String

    init(
        directory: URL,
        maxSessions: Int = 5,
        maxBytes: Int = 5 << 20,
        isEnabled: @escaping @Sendable () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() },
        header: @escaping @Sendable () -> String = { PerfLog.defaultHeader() }
    )

    /// Reads the switch each call, so turning it on or off applies at once.
    var isEnabled: Bool { get }

    /// Appends "<ISO 8601 time with milliseconds> [<category>] <message>". Does nothing when off.
    /// The message is only built when on. Never pass a URL or a request header.
    func log(_ category: String, _ message: @autoclosure () -> String)

    /// Waits until every entry logged so far is written (tests, and before exporting).
    func flush()

    /// Every saved session (this launch's included), oldest first: file name and full text.
    func savedSessions() -> [(name: String, text: String)]
}

// Ahoge/Services/AppLog.swift — new, plus the changed exportFile
/// The shared log's text: header, the recent OSLog lines, then each saved reader performance session.
static func exportText(version: String, recent: [String], sessions: [(name: String, text: String)]) -> String
/// Call sites: AdvancedView.prepareLogs (changed in step 5 to run off the main thread) and
/// `DatabaseErrorView.prepareLogs` in Ahoge/App/AppServices.swift:83 (unchanged, compiles through the default argument).
static func exportFile(perfLog: PerfLog = .shared) throws -> URL
```

## Steps
1. Write the failing tests in `Tests/AhogeTests/PerfLogTests.swift` (`@testable import Ahoge`, XCTest). Each test uses its own new folder under `FileManager.default.temporaryDirectory` (a UUID name) and removes it in `tearDown`. Use a fixed `header: { "HEADER" }` and a `now` that returns a date 1 s later on every call (a small class holding a counter, so file names differ and sort by time). Tests:
   - `testOffWritesNothing`: `isEnabled: { false }`; `log("reader", "x")`, `flush()`; `savedSessions()` is empty, and the folder either does not exist or has no `.log` files.
   - `testOnWritesOneSessionWithHeader`: enabled; log `"a"` and `"b"` in category `"reader"`; `flush()`; one session; its text's first line is `"HEADER"`; it contains `"[reader] a"` and `"[reader] b"`, in that order.
   - `testSessionsSurviveRelaunch`: instance A logs `"first"`, `flush()`; a new instance B on the same folder logs `"second"`, `flush()`; `B.savedSessions()` has 2 sessions, A's first, containing `"first"` and `"second"` respectively.
   - `testKeepsNewestFiveSessions`: 7 instances on the same folder (one shared `now` counter), each logs its index and flushes; `savedSessions()` has 5, holding indexes 2…6 in order.
   - `testSizeCapDeletesOldestFirst`: `maxBytes: 2000`; 3 instances in turn each log 20 lines of 50 characters and flush; afterwards the total size of the `.log` files is at most 2000 bytes, and the newest session is among those kept.
   - `testMilliseconds`: `PerfLog.ms(.milliseconds(12) + .microseconds(340))` is `"12.3"`; `PerfLog.ms(.seconds(1))` is `"1000.0"`.
   - `testExportTextListsSessions`: `AppLog.exportText(version: "1.0", recent: ["r1"], sessions: [("s1.log", "line")])` contains, in order, `"Ahoge 1.0"`, `"r1"`, `"== Reader performance sessions =="`, `"--- s1.log ---"`, `"line"`. With no sessions it contains `"== Reader performance sessions =="` followed by `"(none)"`.
2. Add `Pref.readerPerfLogging` as in Interfaces.
3. Create `PerfLog`:
   - A private serial `DispatchQueue(label: "ahoge.perflog", qos: .utility)` does all file work. `log` checks `isEnabled()` and builds the line (taking `now()` for its timestamp) on the caller's thread, then `queue.async` writes it. Turning the switch off stops new entries at once; the open session file stays.
   - The session file is created on the queue when the first enabled entry arrives. Name: `session-<yyyyMMdd-HHmmss-SSS of now()>-<UUID().uuidString.prefix(4).lowercased()>.log`, formatted by a `DateFormatter` with `en_US_POSIX` locale and the UTC time zone, so names sort by time with a plain string sort. Its first line is `header()`. The folder is created if missing, and `isExcludedFromBackup = true` is set on it (`URLResourceValues`).
   - Creating it first deletes the oldest other `.log` files (plain string sort of names) until, with the new one, at most `maxSessions` remain.
   - Bytes are counted as the UTF-8 length of each line plus 1 for its `\n`, the header line included. Before each append, if the folder's `.log` files plus the new line would exceed `maxBytes`, delete the oldest other sessions first. If the current session alone would still exceed it, stop writing for this instance (later calls do nothing). Keep the running total in a property, so the folder is listed only when the session starts.
   - Append with a `FileHandle` opened once for the session (`seekToEnd`, `write(contentsOf:)`). Each entry is written as soon as the queue reaches it; there is no buffering in memory, as a memory kill can't be caught.
   - Entry timestamps: one shared `ISO8601DateFormatter` instance (thread-safe; UTC by default) with `.withInternetDateTime` and `.withFractionalSeconds`, applied to `now()`.
   - The init stores the `isEnabled` parameter in a private property `enabledCheck`; `var isEnabled: Bool { enabledCheck() }`.
   - `savedSessions()` runs on the queue (`queue.sync`), reads only `session-*.log` files in plain string order, and skips files it can't read as UTF-8.
   - `defaultHeader()`: `"Ahoge \(AppInfo.version), \(machine), \(ProcessInfo.processInfo.operatingSystemVersionString)"`, where `machine` comes from `uname` (`utsname.machine`). It runs on the queue, so it must not touch UIKit.
   - `ms(_:)`: `String(format: "%.1f", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)`.
   - Write errors are logged once to `AppLog.logger.error` and stop this instance's writing. They are never thrown at callers.
4. `AppLog`: add `exportText`. It joins these blocks with `"\n\n"` (one blank line between blocks):
   - `"Ahoge \(version)"`
   - `recent.joined(separator: "\n")`, or `"(none)"` when `recent` is empty
   - the sessions block: the line `"== Reader performance sessions =="`, then each session as `"--- \(name) ---\n" + text`, with trailing `"\n"` characters removed from the text and sessions separated by one blank line; or the line `"(none)"` when there are none.
   Change `exportFile` to call `perfLog.flush()`, then write `exportText(version: AppInfo.version, recent: try recentLines(), sessions: perfLog.savedSessions())` to the same temporary file as now.
Answers for steps 3 and 4:
- `now()` is only called on the caller's thread, in `log`. The session file's name uses the timestamp of the first entry that creates it (passed to the queue with the line), so `now()` never runs on the queue. The test clock still guards its counter with an `NSLock`.
- An entry already accepted by `log` (the switch was on when it was called) is written, even if the switch turns off before the queue reaches it.
- The running total covers every `session-*.log` file in the folder, the current session and its header line included. Keep a `[String: Int]` of file name to size, built when the session starts and updated on each append and deletion.
- The count and size caps only count and delete `session-*.log` files; other files in the folder are left alone.
- A failed deletion of an old session is ignored. A failure to create the folder or the session file, or to write, is a write error: logged once to `AppLog.logger.error("Perf log write failed: \(error.localizedDescription, privacy: .public)")` (`AppLog.logger` is the existing OSLog `Logger` in AppLog.swift), after which this instance stays stopped and never retries.
- In `exportText`, the heading line and the first session (or `(none)`) are joined by `"\n"`.
- `machine`: `var sys = utsname(); uname(&sys); let machine = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }`. Foundation already brings in Darwin, so no extra import is needed.
- `DatabaseErrorView`'s synchronous `exportFile()` call blocking briefly on the flush and file reads is accepted. It is the error screen, and the Do-not rule exempts it.

5. `AdvancedView`: add a section above the logs section:
   - `@AppStorage(Pref.readerPerfLogging.name) private var perfLogging = Pref.readerPerfLogging.defaultValue`
   - `Toggle(isOn: $perfLogging) { Label { Text("Reader performance logging") } icon: { SettingsIcon(systemName: "speedometer", color: .orange) } }`
   - Footer: `Text("Records memory, frame timing and page loading while you read, for Share logs. Costs a little performance while on. Keeps the last 5 sessions.")`
   - `.themedRows()` like the other sections.
   - `prepareLogs()` now does the export off the main thread, as it flushes and reads files: `Task { do { let url = try await Task.detached(priority: .userInitiated) { try AppLog.exportFile() }.value; logFile = url; logError = nil } catch { logError = "Could not read the log: \(error.localizedDescription)" } }`. The view is a SwiftUI `View`, so the `Task` body runs on the main actor and the state assignments stay there.
   - Change the logs footer's default text to: "The last 500 lines Ahoge logged since it opened, and saved reader performance sessions. They can name the titles and sources you used."
6. `SettingsSearch`: under `// Advanced`, add `SettingsEntry(title: "Reader performance logging", place: "Advanced", destination: .advanced, keywords: ["debug", "diagnostics", "stutter", "crash", "memory"])`.
7. `AppDelegate.application(_:didFinishLaunchingWithOptions:)`: add `PerfLog.shared.log("app", "launch")`, so a launch with the switch on starts its session file.

## Process
- Branch `yaaw/reader-performance`, local only: nothing is pushed and CI is not used (user decision, 2026-11-22). The implementer only edits the files in Files, then stops and reports. The orchestrator commits the ticket as one commit `NN: <subject>`, builds it locally with xtool and installs it on the phone over Wi-Fi when the phone is reachable.
- There is no Swift toolchain on this machine. The "fails before the change" evidence is a short explanation of why the new tests can't pass without the change (a missing type, a wrong output). No red commit is pushed.
- The deployment target is iOS 17.0 (project.yml), so `Duration`, `ContinuousClock` and `MainActor.assumeIsolated` need no `@available` guard.
- Swift 5 language mode in both builds (project.yml `SWIFT_VERSION: "5.0"`, Package.swift `.swiftLanguageMode(.v5)`). Warnings are not errors and are not checked by Done when; avoid adding them. Tests use XCTest with `@testable import Ahoge`. New files under `Ahoge/` are picked up by XcodeGen (CI generates the project from project.yml) and by xtool (Package.swift has only the app target). New files under `Tests/AhogeTests/` are picked up by XcodeGen only: tests compile and run only in the iOS CI job. No project file is edited.

## Done when
- [ ] Before the change, the new tests fail because `PerfLog` and `AppLog.exportText` don't exist (explained in the report; the tests can't run locally, as there is no Swift toolchain on Windows).
- [x] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [x] New or changed tests are written but not run: xtool builds only the app target and CI is not used. Their correctness rests on review.
- [x] (run by the implementer before the commit) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- Advanced shows "Reader performance logging", off by default, with the footer text.
- Turn it on, close and reopen the app, then Prepare logs → Share logs: the file has a "== Reader performance sessions ==" section with a session whose first line names Ahoge's version, iPhone16,2 and the iOS version, then a `[app] launch` line.

## Do not
- Add dependencies.
- Touch files not listed above.
- Add `readerPerfLogging` to `Pref.backupNames`.
- Do `PerfLog` file work on the main thread (`DatabaseErrorView` keeps its existing synchronous export; it is the error screen and is not in Files).
- Log any URL, request header, cookie or file path.
- Change any reader behaviour.

## Context
PRD requirements this ticket delivers:
- R1. Advanced has a section "Reader performance logging" with a toggle, off by default. Its footer says it records memory, frame timing and page loading for sharing, costs a little performance while on, and keeps the last 5 sessions.
- R2. While the toggle is on, each app launch writes its entries to its own session file in Application Support. A crash or memory kill ends that file, and the next launch starts a new one.
- R3. At most 5 session files and 5 MB in total are kept; the oldest are deleted first.
- R4. Each entry reaches its session file within 1 s, written on a background queue, never on the main thread.
- R12 (sessions part). "Prepare logs → Share logs" produces one plain text file: today's last 500 lines, then each saved session. Ticket 02 adds MetricKit reports after the sessions.
- R14. No new dependency, and nothing is sent off the phone.

Facts:
- Verified (RESEARCH.md B4): an iOS app can't read its own OSLog from a previous launch, so `AppLog.recentLines` (`OSLogStore(scope: .currentProcessIdentifier)`) loses a crashed session. That is why sessions go to files.
- Verified (project.yml, Package.swift): new files under `Ahoge/` and `Tests/AhogeTests/` are picked up without project edits.
- Existing patterns: `Pref.Key` in `Ahoge/App/Preferences.swift`; `SettingsIcon` and `.themedRows()` in `AdvancedView`; test style in `Tests/AhogeTests/PrefetchLimiterTests.swift`.
