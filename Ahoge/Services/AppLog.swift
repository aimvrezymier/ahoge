import Foundation
import OSLog

/// The app's own log, readable back for "Share logs".
enum AppLog {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.quackyprog.ahoge"
    static let logger = Logger(subsystem: subsystem, category: "app")

    /// The last `limit` lines this app logged since it launched, oldest first.
    static func recentLines(limit: Int = 500) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(at: store.position(timeIntervalSinceLatestBoot: 0), matching: NSPredicate(format: "subsystem == %@", subsystem))
        let formatter = ISO8601DateFormatter()
        let lines = entries.compactMap { $0 as? OSLogEntryLog }.map { entry in
            "\(formatter.string(from: entry.date)) [\(entry.category)] \(entry.composedMessage)"
        }
        return Array(lines.suffix(limit))
    }

    /// The log as a text file in the temporary folder, for the share sheet.
    static func exportFile(perfLog: PerfLog = .shared, metricKit: MetricKitRecorder = .shared) throws -> URL {
        perfLog.flush()
        let text = exportText(version: AppInfo.version, recent: try recentLines(), sessions: perfLog.savedSessions(), reports: metricKit.savedReports())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ahoge-log.txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The shared log's text: header, the recent OSLog lines, each saved reader performance session,
    /// then each saved MetricKit report.
    static func exportText(version: String, recent: [String], sessions: [(name: String, text: String)], reports: [(name: String, text: String)]) -> String {
        [
            "Ahoge \(version)",
            recent.isEmpty ? "(none)" : recent.joined(separator: "\n"),
            "== Reader performance sessions ==\n" + fileBlocks(sessions),
            "== MetricKit reports ==\n" + fileBlocks(reports),
        ].joined(separator: "\n\n")
    }

    private static func fileBlocks(_ files: [(name: String, text: String)]) -> String {
        if files.isEmpty { return "(none)" }
        return files.map { file in
            var text = file.text
            while text.hasSuffix("\n") { text.removeLast() }
            return "--- \(file.name) ---\n" + text
        }.joined(separator: "\n\n")
    }
}
