import XCTest
@testable import Ahoge

final class PerfLogTests: XCTestCase {
    /// A clock that moves 1 s on every call, so session file names differ and sort by time.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Date {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            return Date(timeIntervalSince1970: 1_700_000_000 + Double(count))
        }
    }

    private var folder: URL!
    private let clock = Clock()

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func makeLog(maxBytes: Int = 5 << 20, enabled: Bool = true) -> PerfLog {
        let clock = clock
        return PerfLog(
            directory: folder,
            maxBytes: maxBytes,
            isEnabled: { enabled },
            now: { clock.next() },
            header: { "HEADER" }
        )
    }

    private func logFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "log" }
    }

    func testOffWritesNothing() {
        let log = makeLog(enabled: false)
        log.log("reader", "x")
        log.flush()
        XCTAssertTrue(log.savedSessions().isEmpty)
        XCTAssertTrue(logFiles().isEmpty)
    }

    func testOnWritesOneSessionWithHeader() throws {
        let log = makeLog()
        log.log("reader", "a")
        log.log("reader", "b")
        log.flush()
        let sessions = log.savedSessions()
        XCTAssertEqual(sessions.count, 1)
        let text = try XCTUnwrap(sessions.first?.text)
        XCTAssertEqual(text.components(separatedBy: "\n").first, "HEADER")
        let a = try XCTUnwrap(text.range(of: "[reader] a"))
        let b = try XCTUnwrap(text.range(of: "[reader] b"))
        XCTAssertLessThan(a.lowerBound, b.lowerBound)
    }

    func testSessionsSurviveRelaunch() {
        let a = makeLog()
        a.log("reader", "first")
        a.flush()
        let b = makeLog()
        b.log("reader", "second")
        b.flush()
        let sessions = b.savedSessions()
        XCTAssertEqual(sessions.count, 2)
        XCTAssertTrue(sessions[0].text.contains("first"))
        XCTAssertTrue(sessions[1].text.contains("second"))
    }

    func testKeepsNewestFiveSessions() {
        var last: PerfLog?
        for index in 0..<7 {
            let log = makeLog()
            log.log("reader", "index\(index)")
            log.flush()
            last = log
        }
        let sessions = last?.savedSessions() ?? []
        XCTAssertEqual(sessions.count, 5)
        for (offset, session) in sessions.enumerated() {
            XCTAssertTrue(session.text.contains("index\(offset + 2)"), "session \(offset)")
        }
    }

    func testSizeCapDeletesOldestFirst() {
        let line = String(repeating: "x", count: 50)
        var last: PerfLog?
        for index in 0..<3 {
            let log = makeLog(maxBytes: 2000)
            for _ in 0..<20 { log.log("r", "\(index)\(line)") }
            log.flush()
            last = log
        }
        let total = logFiles().reduce(0) { sum, url in
            sum + ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
        }
        XCTAssertLessThanOrEqual(total, 2000)
        let sessions = last?.savedSessions() ?? []
        XCTAssertFalse(sessions.isEmpty)
        XCTAssertTrue(sessions.last?.text.contains("2" + line) ?? false)
    }

    func testMilliseconds() {
        XCTAssertEqual(PerfLog.ms(.milliseconds(12) + .microseconds(340)), "12.3")
        XCTAssertEqual(PerfLog.ms(.seconds(1)), "1000.0")
    }

    func testExportTextListsSessions() throws {
        let text = AppLog.exportText(version: "1.0", recent: ["r1"], sessions: [("s1.log", "line")], reports: [])
        var from = text.startIndex
        for needle in ["Ahoge 1.0", "r1", "== Reader performance sessions ==", "--- s1.log ---", "line"] {
            let found = try XCTUnwrap(text.range(of: needle, range: from..<text.endIndex), needle)
            from = found.upperBound
        }
        let empty = AppLog.exportText(version: "1.0", recent: ["r1"], sessions: [], reports: [])
        let heading = try XCTUnwrap(empty.range(of: "== Reader performance sessions =="))
        XCTAssertNotNil(empty.range(of: "(none)", range: heading.upperBound..<empty.endIndex))
    }
}
