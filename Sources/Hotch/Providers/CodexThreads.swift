import Foundation

/// The Codex thread list. Keep the normal cadence while visible or active.
/// A quiet, hidden list only needs an occasional reconciliation.
///
/// The sessions page rescans every few seconds while it is visible. A scan is
/// directory listings and file stats; starting a Codex child process that often
/// would not be. So a scan reads this cache, and a stale cache schedules one
/// background refresh whose answer the *next* scan picks up. Nothing here runs
/// on a timer of its own: if no surface asks for sessions, no child is started.
final class CodexThreadCache: @unchecked Sendable {
    static let shared = CodexThreadCache()

    /// Floor between two `thread/list` reads, success or failure alike, so a
    /// broken CLI cannot turn the scan cadence into a spawn loop.
    static let refreshInterval: TimeInterval = 30
    static let quietInterval: TimeInterval = 120
    static let limit = 10

    private let lock = NSLock()
    private var threads: [CodexThread] = []
    private var fetchedAt: Date?
    private var lastAttempt: Date?
    private var inFlight = false

    var snapshot: [CodexThread] {
        lock.lock()
        defer { lock.unlock() }
        return threads
    }

    static func interval(visible: Bool, threads: [CodexThread], fetchedAt: Date?,
                         latestChange: Date) -> TimeInterval {
        guard !visible, let fetchedAt, latestChange <= fetchedAt else { return refreshInterval }
        for thread in threads {
            if case .active = thread.status { return refreshInterval }
        }
        return quietInterval
    }

    func refreshIfDue(now: Date, visible: Bool, latestChange: Date) {
        lock.lock()
        let interval = Self.interval(visible: visible, threads: threads, fetchedAt: fetchedAt,
                                     latestChange: latestChange)
        let due = !inFlight && (lastAttempt.map { now.timeIntervalSince($0) >= interval } ?? true)
        if due {
            inFlight = true
            lastAttempt = now
        }
        lock.unlock()

        if due {
            DispatchQueue.global(qos: .utility).async { [self] in
                _ = refreshNow()
            }
        }
    }

    /// One blocking read, for the background refresh and for `--diag-full`.
    @discardableResult
    func refreshNow() -> [CodexThread]? {
        let started = Date()
        // Same readiness the usage row uses: no binary or no sign-in means
        // nothing to list, and no reason to start anything.
        let fetched = CodexProvider.readiness() == .ready
            ? CodexAppServer.fetchThreads(limit: Self.limit)
            : nil
        lock.lock()
        if let fetched {
            threads = fetched
            // A write during the request still needs to wake the next scan.
            fetchedAt = started
        }
        inFlight = false
        lastAttempt = Date()
        lock.unlock()
        return fetched
    }

    /// Seeds the cache from a read made elsewhere (the diagnostics run both
    /// reads in one child).
    func store(_ fetched: [CodexThread]) {
        lock.lock()
        threads = fetched
        fetchedAt = Date()
        lastAttempt = Date()
        lock.unlock()
    }
}
