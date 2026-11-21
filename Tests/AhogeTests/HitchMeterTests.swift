import XCTest
@testable import Ahoge

final class HitchMeterTests: XCTestCase {
    private let f = 1.0 / 120
    private let start = 100.0

    private struct Result {
        var longs: [HitchMeter.LongFrame] = []
        var seconds: [HitchMeter.Second] = []
    }

    private func feed(_ meter: inout HitchMeter, _ t: inout Double, _ result: inout Result, gap: Double? = nil) {
        t += gap ?? f
        let out = meter.frame(timestamp: t, targetTimestamp: t + f)
        if let long = out.long { result.longs.append(long) }
        if let second = out.second { result.seconds.append(second) }
    }

    func testFirstFrameOnlyStarts() {
        var meter = HitchMeter()
        let out = meter.frame(timestamp: start, targetTimestamp: start + f)
        XCTAssertNil(out.long)
        XCTAssertNil(out.second)
    }

    func testSteadyFramesHaveNoHitch() {
        var meter = HitchMeter()
        var result = Result()
        var t = start
        _ = meter.frame(timestamp: t, targetTimestamp: t + f)
        for _ in 0..<144 { feed(&meter, &t, &result) }
        XCTAssertTrue(result.longs.isEmpty)
        XCTAssertEqual(result.seconds.count, 1)
        XCTAssertEqual(result.seconds[0].hitchMilliseconds, 0, accuracy: 0.5)
        XCTAssertTrue(abs(result.seconds[0].frames - 120) <= 1)
    }

    func testLongFrameIsReported() {
        var meter = HitchMeter()
        var result = Result()
        var t = start
        _ = meter.frame(timestamp: t, targetTimestamp: t + f)
        for _ in 0..<30 { feed(&meter, &t, &result) }
        feed(&meter, &t, &result, gap: 0.050)
        while result.seconds.isEmpty { feed(&meter, &t, &result) }
        XCTAssertEqual(result.longs.count, 1)
        XCTAssertEqual(result.longs[0].duration, 0.050, accuracy: 0.0001)
        XCTAssertEqual(result.longs[0].expected, f, accuracy: 1e-9)
        let window = result.seconds[0].at - start
        XCTAssertEqual(result.seconds[0].hitchMilliseconds, (0.050 - f) * 1000 / window, accuracy: 0.5)
    }

    func testMissedFrameUnderTwiceIsLateButNotLong() {
        var meter = HitchMeter()
        var result = Result()
        var t = start
        _ = meter.frame(timestamp: t, targetTimestamp: t + f)
        for _ in 0..<30 { feed(&meter, &t, &result) }
        feed(&meter, &t, &result, gap: 0.015)
        while result.seconds.isEmpty { feed(&meter, &t, &result) }
        XCTAssertTrue(result.longs.isEmpty)
        let window = result.seconds[0].at - start
        XCTAssertEqual(result.seconds[0].hitchMilliseconds, (0.015 - f) * 1000 / window, accuracy: 0.5)
    }

    func testResetForgetsPreviousFrame() {
        var meter = HitchMeter()
        _ = meter.frame(timestamp: start, targetTimestamp: start + f)
        _ = meter.frame(timestamp: start + f, targetTimestamp: start + 2 * f)
        meter.reset()
        let out = meter.frame(timestamp: start + 5, targetTimestamp: start + 5 + f)
        XCTAssertNil(out.long)
        XCTAssertNil(out.second)
    }
}
