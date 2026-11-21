import XCTest
@testable import Ahoge

final class MetricKitRecorderTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    func testSavesReportJSON() {
        let recorder = MetricKitRecorder(directory: folder)
        recorder.save(Data(#"{"a":1}"#.utf8), kind: "diagnostics", at: Date(timeIntervalSince1970: 1_700_000_000))
        let reports = recorder.savedReports()
        XCTAssertEqual(reports.count, 1)
        XCTAssertTrue(reports.first?.name.hasSuffix("-diagnostics.json") ?? false)
        XCTAssertEqual(reports.first?.text, #"{"a":1}"#)
    }

    func testKeepsNewestTwenty() {
        let recorder = MetricKitRecorder(directory: folder, maxReports: 20)
        for i in 0..<22 {
            recorder.save(Data(#"{"i":\#(i)}"#.utf8), kind: "metrics", at: Date(timeIntervalSince1970: 1_700_000_000 + Double(i)))
        }
        let reports = recorder.savedReports()
        XCTAssertEqual(reports.count, 20)
        XCTAssertEqual(reports.first?.text, #"{"i":2}"#)
        XCTAssertEqual(reports.last?.text, #"{"i":21}"#)
    }

    func testExportTextListsReports() throws {
        let text = AppLog.exportText(version: "1.0", recent: [], sessions: [], reports: [("r.json", "{}")])
        var from = text.startIndex
        for needle in ["== Reader performance sessions ==", "== MetricKit reports ==", "--- r.json ---", "{}"] {
            let found = try XCTUnwrap(text.range(of: needle, range: from..<text.endIndex), needle)
            from = found.upperBound
        }
        let empty = AppLog.exportText(version: "1.0", recent: [], sessions: [], reports: [])
        let heading = try XCTUnwrap(empty.range(of: "== MetricKit reports =="))
        XCTAssertNotNil(empty.range(of: "(none)", range: heading.upperBound..<empty.endIndex))
    }
}
