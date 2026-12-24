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
    /// `owner` is the reader that asked for the job.
    private var waiting: [(key: String, owner: UUID, job: @Sendable () async -> Void)] = []

    init(limit: Int) { self.limit = limit }

    /// Replaces the waiting jobs of `owner` with `jobs`, in order, ahead of any other reader's. A key
    /// given twice is added once. Running jobs finish; a job whose key is running waits for that one, as it
    /// may have been cancelled for a page that is wanted again. After one that succeeded it finds the page
    /// in memory.
    func replaceWaiting(with jobs: [(key: String, job: @Sendable () async -> Void)], owner: UUID) {
        var seen: Set<String> = []
        let added = jobs.filter { seen.insert($0.key).inserted }.map { (key: $0.key, owner: owner, job: $0.job) }
        waiting = added + waiting.filter { $0.owner != owner }
        startWaiting()
    }

    /// Drops every job that has not started; running ones finish.
    func cancelAll() { waiting.removeAll() }

    /// Drops the jobs of `owner` that have not started; running ones finish.
    func cancelAll(owner: UUID) { waiting.removeAll { $0.owner == owner } }

    private func startWaiting() {
        // Jobs behind one that waits for its own key go first.
        while running.count < limit, let index = waiting.firstIndex(where: { !running.contains($0.key) }) {
            let next = waiting.remove(at: index)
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
