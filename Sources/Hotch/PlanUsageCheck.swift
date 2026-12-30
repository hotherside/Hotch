import Foundation

/// Isolated fixtures for the usage card. No account, disk history or
/// running instance of Hotch is involved.
@MainActor
enum PlanUsageCheck {
    static func runBlockingAndExit() -> Never {
        var failures = 0
        func check(_ title: String, _ passed: Bool) {
            print("  \(passed ? "ok  " : "FAIL")  \(title)")
            if !passed { failures += 1 }
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func series(_ entries: [(Double, Double)]) -> PlanActivitySeries {
            PlanActivitySeries(samples: entries.map {
                UsageSample(time: now.addingTimeInterval($0.0 * 60), consumedPercent: $0.1)
            }, now: now)
        }
        check("no samples give no trend", series([]).total == nil)
        check("a single sample does not mean zero", series([(-1, 50)]).total == nil)
        check("a measured plateau is zero", series([(-4, 50), (-2, 50)]).total == 0)
        let bounded = series([(-91, 5), (-90, 10), (-88, 12), (-85, 13), (-2, 30), (0, 34), (2, 40)])
        check("buckets include now and exclude future and old samples",
              bounded.bins.count == 18 && bounded.bins[0] == 2 && bounded.bins[1] == 1
              && bounded.bins[17] == 4 && bounded.total == 7)
        check("a gap between scans does not count as spend", bounded.bins[16] == nil)
        check("a reset starts a new baseline",
              series([(-7, 95), (-5, 99), (-3, 2), (-1, 5)]).total == 7)
        check("small reversals are not counted twice",
              series([(-8, 15), (-6, 17), (-4, 16), (-2, 17), (0, 18)]).total == 3)

        let used = UsageDisplayMode.used, left = UsageDisplayMode.remaining
        check("24% busy means 76% idle", used.meterPercent(24) == 24 && left.meterPercent(24) == 76)
        check("meter rounding stays complementary at ties and boundaries",
              [-1, 0, 0.5, 28.5, 99.5, 100, 101].allSatisfy {
                  used.meterPercent($0) + left.meterPercent($0) == 100 && (0...100).contains(left.meterPercent($0))
              })
        var memory = MemoryReading(totalBytes: 100, usedBytes: 59, appBytes: 40, wiredBytes: 10,
                                   compressedBytes: 9, cachedBytes: 30, freeBytes: 11, pressure: .normal,
                                   pressurePercent: 10, swapUsedBytes: 0, swapTotalBytes: 0)
        check("RAM left includes reclaimable cache and mirrors the meter",
              used.memoryBytes(memory) == 59 && left.memoryBytes(memory) == 41
              && left.meterPercent(memory.usedPercent) == 41)
        memory.usedBytes = 101
        check("a transient overshoot cannot underflow RAM left", left.memoryBytes(memory) == 0)
        let usage = Snapshot.demoUsages(now: now)[0]
        let tightest = usage.tightestWindow
        check("home and detail choose the most consumed window", tightest?.shortWindowLabel == "5h")
        check("both display directions match the meter",
              tightest?.fillShare(.used) == 0.63 && tightest?.fillShare(.remaining) == 0.37)
        let sessions = SessionStore()
        let others = Snapshot.demoSessions(now: now)
        let chat = AntigravityCLI.Conversation(id: "test-123", title: "Fixture", modifiedAt: now, isActive: true)
        sessions.antigravityEnabled = true
        sessions.sessions = others + SessionScanner.antigravitySessions([chat], now: now)
        AntigravitySessionCache.shared.store([chat], at: now)
        sessions.antigravityEnabled = false
        check("switching Gemini off removes only its own chats and clears their cache",
              sessions.sessions == others &&
              AntigravitySessionCache.shared.current(now: now, refresh: false).conversations.isEmpty)

        let pages = PopoverPageModel()
        pages.inspectUsage(usage.providerID, windowLabel: "5h")
        pages.inspectUsage(usage.providerID, windowLabel: "7d")
        check("switching windows preserves the return destination",
              pages.page == .ai && pages.usageDetail?.origin == .home && pages.usageDetail?.windowLabel == "7d")
        pages.select(.ai)
        check("reselecting AI exits detail", pages.usageDetail == nil)
        pages.inspectUsage("codex", windowLabel: "7d")
        check("the account list is a return destination", pages.usageDetail?.origin == .ai)
        pages.change(by: 1)
        check("swiping to Mac clears the selected limit", pages.page == .mac && pages.usageDetail == nil)
        print(failures == 0 ? "Plan usage checks passed." : "\(failures) plan usage checks failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
