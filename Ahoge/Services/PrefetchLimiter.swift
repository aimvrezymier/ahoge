import UIKit

/// Runs reader prefetches at most `limit` at a time, in the order given, so a fast scroll
/// never starts dozens of decodes at once. The reader replaces the waiting jobs on every move, so
/// pages it has passed are dropped and the nearest page goes first.
actor PrefetchLimiter {
    static let shared: PrefetchLimiter = {
        let limiter = PrefetchLimiter(limit: 3)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            Task { await limiter.cancelAll() }
        }
        return limiter
    }()

    private let limit: Int
    private var running: Set<String> = []
    private var waiting: [(key: String, job: @Sendable () async -> Void)] = []

    init(limit: Int) { self.limit = limit }

    /// Replaces every waiting job with `jobs`, in order. Running jobs finish; a key already running is
    /// not added, and a key given twice is added once.
    func replaceWaiting(with jobs: [(key: String, job: @Sendable () async -> Void)]) {
        var seen = running
        waiting = jobs.filter { seen.insert($0.key).inserted }
        startWaiting()
    }

    /// Drops the jobs that have not started; running ones finish.
    func cancelAll() { waiting.removeAll() }

    private func startWaiting() {
        while running.count < limit, !waiting.isEmpty {
            let next = waiting.removeFirst()
            running.insert(next.key)
            Task(priority: .utility) {
                await next.job()
                self.finished(next.key)
            }
        }
    }

    private func finished(_ key: String) {
        running.remove(key)
        startWaiting()
    }
}
