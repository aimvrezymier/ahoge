import XCTest
@testable import Ahoge

final class PrefetchLimiterTests: XCTestCase {
    private let owner = UUID()

    /// Jobs that record how many run at once and wait until the test opens the gate.
    private actor Probe {
        private(set) var running = 0
        private(set) var most = 0
        private(set) var started: [String] = []
        private(set) var finished = 0
        /// Whether two jobs of one key ever ran at once.
        private(set) var overlapped = false
        private var runningKeys: Set<String> = []
        private var open = false
        private var released: Set<String> = []

        func run(_ key: String) async {
            if !runningKeys.insert(key).inserted { overlapped = true }
            running += 1
            most = max(most, running)
            started.append(key)
            while !open, !released.contains(key) { try? await Task.sleep(nanoseconds: 5_000_000) }
            running -= 1
            runningKeys.remove(key)
            finished += 1
        }

        func openGate() { open = true }
        /// Lets the jobs of `key` finish, the others keep waiting.
        func release(_ key: String) { released.insert(key) }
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
        await limiter.replaceWaiting(with: jobs(["0", "1", "2", "3", "4", "5", "0", "5"], probe), owner: owner)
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
        await limiter.replaceWaiting(with: jobs(keys, probe), owner: owner)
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
        await limiter.replaceWaiting(with: jobs(["0", "1", "2", "3"], probe), owner: owner)
        try await waitUntil { await probe.started.count == 1 }
        // "1" and "2" were passed; "5" and "4" arrive in the order the reader now wants them.
        await limiter.replaceWaiting(with: jobs(["3", "5", "4"], probe), owner: owner)
        await probe.openGate()
        try await waitUntil { await probe.finished == 4 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = await probe.started
        XCTAssertEqual(started, ["0", "3", "5", "4"])
    }

    func testAJobWhoseKeyIsRunningStartsOnceThatOneFinished() async throws {
        let limiter = PrefetchLimiter(limit: 2)
        let probe = Probe()
        await limiter.replaceWaiting(with: jobs(["0", "1"], probe), owner: owner)
        try await waitUntil { await probe.started.count == 2 }
        // "0" is wanted again while it still runs.
        await limiter.replaceWaiting(with: jobs(["0", "2", "3"], probe), owner: owner)
        await probe.release("1")
        // It does not hold up "2" behind it.
        try await waitUntil { await probe.started.count == 3 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let early = await probe.started
        XCTAssertEqual(Array(early.dropFirst(2)), ["2"])
        await probe.release("0")
        try await waitUntil { await probe.started.count == 5 }
        await probe.openGate()
        try await waitUntil { await probe.finished == 5 }
        let started = await probe.started
        XCTAssertEqual(Array(started.dropFirst(2)), ["2", "0", "3"])
        let overlapped = await probe.overlapped
        XCTAssertFalse(overlapped)
    }

    func testCancelAllDropsTheWaitingJobs() async throws {
        let limiter = PrefetchLimiter(limit: 2)
        let probe = Probe()
        await limiter.replaceWaiting(with: jobs(["0", "1", "2", "3"], probe), owner: owner)
        try await waitUntil { await probe.started.count == 2 }
        await limiter.cancelAll()
        await probe.openGate()
        try await waitUntil { await probe.finished == 2 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = await probe.started
        XCTAssertEqual(started.sorted(), ["0", "1"])
    }

    func testCancelAllOfOneOwnerKeepsTheOthersJobs() async throws {
        let limiter = PrefetchLimiter(limit: 1)
        let probe = Probe()
        let other = UUID()
        await limiter.replaceWaiting(with: jobs(["0", "1"], probe), owner: owner)
        try await waitUntil { await probe.started.count == 1 }
        await limiter.replaceWaiting(with: jobs(["2", "3"], probe), owner: other)
        // The closed reader's late jobs replace only its own, and then go.
        await limiter.replaceWaiting(with: jobs(["4"], probe), owner: owner)
        await limiter.cancelAll(owner: owner)
        await probe.openGate()
        try await waitUntil { await probe.finished == 3 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = await probe.started
        XCTAssertEqual(started, ["0", "2", "3"])
    }
}
