import Foundation
import OSLog

/// Reader performance log: one file per app launch, kept across launches so the session that
/// crashed can still be shared. Entries are appended on a serial background queue.
final class PerfLog: @unchecked Sendable {
    static let shared = PerfLog(directory: PerfLog.defaultDirectory(), isEnabled: { Pref.readerPerfLogging.value() })

    /// Application Support/PerfLogs (created on first write).
    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("PerfLogs", isDirectory: true)
    }

    /// "Ahoge <AppInfo.version>, <machine e.g. iPhone16,2>, <ProcessInfo.processInfo.operatingSystemVersionString>".
    /// Safe on any thread: it uses no UIKit.
    static func defaultHeader() -> String {
        var sys = utsname()
        uname(&sys)
        let machine = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        return "Ahoge \(AppInfo.version), \(machine), \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    /// Milliseconds with one decimal, e.g. "12.3", for log entries.
    static func ms(_ duration: Duration) -> String {
        let d = duration.components
        return String(format: "%.1f", Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15)
    }

    private static let entryFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private let directory: URL
    private let maxSessions: Int
    private let maxBytes: Int
    private let enabledCheck: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let header: @Sendable () -> String
    private let queue = DispatchQueue(label: "ahoge.perflog", qos: .utility)

    // Touched only on `queue`.
    private var handle: FileHandle?
    private var currentName: String?
    private var sizes: [String: Int] = [:]
    private var total = 0
    private var stopped = false
    private lazy var nameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter
    }()

    init(
        directory: URL,
        maxSessions: Int = 5,
        maxBytes: Int = 5 << 20,
        isEnabled: @escaping @Sendable () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() },
        header: @escaping @Sendable () -> String = { PerfLog.defaultHeader() }
    ) {
        self.directory = directory
        self.maxSessions = max(1, maxSessions)
        self.maxBytes = maxBytes
        self.enabledCheck = isEnabled
        self.now = now
        self.header = header
    }

    /// Reads the switch each call, so turning it on or off applies at once.
    var isEnabled: Bool { enabledCheck() }

    /// Appends "<ISO 8601 time with milliseconds> [<category>] <message>". Does nothing when off.
    /// The message is only built when on. Never pass a URL or a request header.
    func log(_ category: String, _ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let date = now()
        let line = "\(Self.entryFormatter.string(from: date)) [\(category)] \(message())"
        queue.async { self.write(line, at: date) }
    }

    /// Waits until every entry logged so far is written (tests, and before exporting).
    func flush() {
        queue.sync {}
    }

    /// Every saved session (this launch's included), oldest first: file name and full text.
    func savedSessions() -> [(name: String, text: String)] {
        queue.sync {
            sessionNames().compactMap { name in
                guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
                      let text = String(data: data, encoding: .utf8) else { return nil }
                return (name: name, text: text)
            }
        }
    }

    // MARK: Queue work

    private func sessionNames() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasPrefix("session-") && $0.hasSuffix(".log") }.sorted()
    }

    private func fail(_ error: Error) {
        stopped = true
        try? handle?.close()
        handle = nil
        AppLog.logger.error("Perf log write failed: \(error.localizedDescription, privacy: .public)")
    }

    private func write(_ line: String, at date: Date) {
        guard !stopped else { return }
        if handle == nil {
            do { try startSession(at: date) } catch { fail(error); return }
            guard append(header()) else { return }
        }
        append(line)
    }

    private func startSession(at date: Date) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = directory
        try? folder.setResourceValues(values)

        var existing = sessionNames()
        while existing.count > maxSessions - 1 {
            let oldest = existing.removeFirst()
            try? fm.removeItem(at: directory.appendingPathComponent(oldest))
        }
        sizes = [:]
        total = 0
        for name in existing {
            let size = (try? fm.attributesOfItem(atPath: directory.appendingPathComponent(name).path)[.size] as? Int) ?? 0
            sizes[name] = size
            total += size
        }

        let name = "session-\(nameFormatter.string(from: date))-\(UUID().uuidString.prefix(4).lowercased()).log"
        let url = directory.appendingPathComponent(name)
        guard fm.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
        currentName = name
        sizes[name] = 0
    }

    /// Writes one line, first deleting the oldest other sessions if the size cap needs room.
    /// Returns false when the instance stopped.
    @discardableResult
    private func append(_ line: String) -> Bool {
        guard let handle, let currentName, !stopped else { return false }
        let data = Data((line + "\n").utf8)
        if total + data.count > maxBytes {
            for name in sizes.keys.sorted() where name != currentName {
                guard total + data.count > maxBytes else { break }
                if (try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))) != nil {
                    total -= sizes[name] ?? 0
                    sizes[name] = nil
                }
            }
            if total + data.count > maxBytes {
                stopped = true
                try? handle.close()
                self.handle = nil
                return false
            }
        }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            fail(error)
            return false
        }
        sizes[currentName, default: 0] += data.count
        total += data.count
        return true
    }
}
