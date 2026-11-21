import Foundation
import MetricKit

/// Saves MetricKit payloads (crash, hang and exit-reason reports) as JSON files, newest 20 kept.
/// Always on: MetricKit costs nothing until iOS delivers a report.
final class MetricKitRecorder: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MetricKitRecorder(directory: MetricKitRecorder.defaultDirectory())

    /// Application Support/MetricKit (created on first save).
    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MetricKit", isDirectory: true)
    }

    private let directory: URL
    private let maxReports: Int
    private let queue = DispatchQueue(label: "ahoge.metrickit", qos: .utility)
    private let nameFormatter: DateFormatter
    private var started = false

    init(directory: URL, maxReports: Int = 20) {
        self.directory = directory
        self.maxReports = maxReports
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        nameFormatter = formatter
        super.init()
    }

    /// Subscribes to MetricKit. Call once at launch.
    func start() {
        guard !started else { return }
        started = true
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            save(payload.jsonRepresentation(), kind: "metrics")
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            save(payload.jsonRepresentation(), kind: "diagnostics")
        }
    }

    /// Writes one report, then deletes the oldest reports (by name) beyond `maxReports`.
    func save(_ json: Data, kind: String, at date: Date = Date()) {
        queue.sync {
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var folder = directory
                try? folder.setResourceValues(values)

                let suffix = UUID().uuidString.prefix(4).lowercased()
                let name = "report-\(nameFormatter.string(from: date))-\(suffix)-\(kind).json"
                try json.write(to: directory.appendingPathComponent(name), options: .atomic)

                let names = reportNames()
                if names.count > maxReports {
                    for old in names.prefix(names.count - maxReports) {
                        try? fm.removeItem(at: directory.appendingPathComponent(old))
                    }
                }
            } catch {
                AppLog.logger.error("MetricKit save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Every saved report, oldest first: file name and JSON text.
    func savedReports() -> [(name: String, text: String)] {
        queue.sync {
            reportNames().compactMap { name in
                guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
                      var text = String(data: data, encoding: .utf8) else { return nil }
                while text.hasSuffix("\n") { text.removeLast() }
                return (name: name, text: text)
            }
        }
    }

    /// Report file names in plain string order; call on the queue.
    private func reportNames() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("report-") && $0.hasSuffix(".json") }.sorted()
    }
}
