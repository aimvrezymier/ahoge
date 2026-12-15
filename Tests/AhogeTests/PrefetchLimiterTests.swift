import XCTest
@testable import Ahoge

final class PrefetchLimiterTests: XCTestCase {
    /// Jobs that record how many run at once and wait until the test opens the gate.
    private actor Probe {
        private(set) var running = 0
        private(set) var most = 0
        private(set) var started: [String] = []
        private(set) var finished = 0
        private var open = false

        func run(_ key: String) async {
            running += 1
            most = max(most, running)
            started.append(key)
            while !open { try? await Task.sleep(nanoseconds: 5_000_000) }
            running -= 1
            finished += 1
        }

        func openGate() { open = true }
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<400 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out")
    }

    private func jobs(_ keys: [String], _ probe: Probe) -> [(key: String, job: @Sendable () async -> Void)] {
        keys.map { key in (key: key, job: { @Sendable in await probe.run(key) }) }
    }

    func testAtMostThreeRunAtOnceInOrderWithoutDuplicates() async throws {
        let limiter = PrefetchLimiter(limit: 3)
        let probe = Probe()
        await limiter.replaceWaiting(with: jobs(["0", "1", "2", "3", "4", "5", "0", "5"], probe))
        try await waitUntil { await probe.started.count == 3 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let early = await probe.started
        XCTAssertEqual(early.sorted(), ["0", "1", "2"])
        await probe.openGate()
        try await waitUntil { await probe.finished == 6 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = await probe.started
        let most = await probe.most
        XCTAssertEqual(started.sorted(), ["0", "1", "2", "3", "4", "5"])
        XCTAssertEqual(most, 3)
    }

    func testSharedLimiterRunsThreeAtOnce() async throws {
        let limiter = PrefetchLimiter.shared
        let probe = Probe()
        let keys = (0..<6).map { "shared-\($0)" }
        await limiter.replaceWaiting(with: jobs(keys, probe))
        try await waitUntil { await probe.started.count == 3 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let early = await probe.started
        XCTAssertEqual(early.sorted(), Array(keys.prefix(3)))
        await limiter.cancelAll()
        await probe.openGate()
        try await waitUntil { await probe.finished == 3 }
    }

    func testReplaceWaitingDropsPassedJobsAndKeepsTheNewOrder() async throws {
        // One at a time, so the order jobs start in is the order they were given.
        let limiter = PrefetchLimiter(limit: 1)
        let probe = Probe()
        await limiter.replaceWaiting(with: jobs(["0", "1", "2", "3"], probe))
        try await waitUntil { await probe.started.count == 1 }
        // "1" and "2" were passed; "5" and "4" arrive in the order the reader now wants them.
        await limiter.replaceWaiting(with: jobs(["3", "5", "4"], probe))
        await probe.openGate()
        try await waitUntil { await probe.finished == 4 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = await probe.started
        XCTAssertEqual(started, ["0", "3", "5", "4"])
    }

    func testReplaceWaitingDoesNotAddARunningKeyAgain() async throws {
        let limiter = PrefetchLimiter(limit: 2)
        let probe = Probe()
        await limiter.replaceWaiting(with: jobs(["0", "1", "2"], probe))
        try await waitUntil { await probe.started.count == 2 }
        await limiter.replaceWaiting(with: jobs(["1", "2", "0"], probe))
        await probe.openGate()
        try await waitUntil { await probe.finished == 3 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = await probe.started
        XCTAssertEqual(started, ["0", "1", "2"])
    }

    func testCancelAllDropsTheWaitingJobs() async throws {
        let limiter = PrefetchLimiter(limit: 2)
        let probe = Probe()
        await limiter.replaceWaiting(with: jobs(["0", "1", "2", "3"], probe))
        try await waitUntil { await probe.started.count == 2 }
        await limiter.cancelAll()
        await probe.openGate()
        try await waitUntil { await probe.finished == 2 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = await probe.started
        XCTAssertEqual(started, ["0", "1"])
    }
}
