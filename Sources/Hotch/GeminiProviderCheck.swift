import Foundation

/// `--check-gemini`: exercises the Antigravity CLI (`agy usage --json`) parser
/// and `GeminiProvider` state transitions on offline fixtures without starting
/// any subprocess or touching saved user state.
enum GeminiProviderCheck {
    static func runBlockingAndExit() -> Never {
        var failures = 0
        func check(_ name: String, _ passed: Bool) {
            print("  \(passed ? "ok  " : "FAIL")  \(name)")
            if !passed { failures += 1 }
        }

        // 1. Standard Gemini + untouched 3P response (exact shape of `agy usage --json`).
        let standard = """
        {"conversation_id":"","status":"SUCCESS","duration_seconds":0,"num_turns":0,
         "command":{"name":"usage","data":{"groups":[
           {"name":"Gemini Models","buckets":[
             {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.9589,"reset_time":"2026-12-14T13:49:37Z"},
             {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.85,"reset_time":"2026-12-07T18:49:37Z"}
           ]},
           {"name":"Claude and GPT models","buckets":[
             {"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},
             {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}
           ]}
         ]}}}
        """
        if case .reply(let reply) = AntigravityCLI.parse(stdout: Data(standard.utf8)) {
            check("untouched 3P pool is omitted, leaving 2 Gemini windows", reply.windows.count == 2)
            check("session window sorts before weekly window",
                  reply.windows.first?.kind == .session && reply.windows.last?.kind == .week)
            check("5h remaining_fraction 0.85 maps to 15% used",
                  abs((reply.windows.first?.consumedPercent ?? -1) - 15.0) < 0.01)
            check("weekly remaining_fraction 0.9589 maps to 4.11% used",
                  abs((reply.windows.last?.consumedPercent ?? -1) - 4.11) < 0.01)
            check("valid ISO8601 reset_time is parsed",
                  reply.windows.first?.resetsAt != nil && reply.windows.last?.resetsAt != nil)
            check("shortWindowLabel uses 5h and 7d",
                  reply.windows.first?.shortWindowLabel == "5h" && reply.windows.last?.shortWindowLabel == "7d")
        } else {
            check("standard fixture parses as reply", false)
        }

        // 2. Active 3P pool surfaces as scoped windows without colliding with Gemini's Session/Week.
        let active3P = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.8,"reset_time":"2026-12-14T13:49:37Z"}
          ]},
          {"name":"Claude and GPT models","buckets":[
            {"id":"3p-weekly","window":"weekly","remaining_fraction":0.6,"reset_time":"2026-12-14T13:49:37Z"},
            {"id":"3p-5h","window":"5h","remaining_fraction":0.75,"reset_time":"2026-12-07T18:49:37Z"}
          ]}
        ]}}}
        """
        if case .reply(let reply) = AntigravityCLI.parse(stdout: Data(active3P.utf8)) {
            check("active 3P pool adds scoped windows (4 total)", reply.windows.count == 4)
            check("epoch-0 reset_time on untouched Gemini 5h becomes nil",
                  reply.windows.first(where: { $0.kind == .session })?.resetsAt == nil)
            let scopedWeek = reply.windows.first(where: { $0.kind == .weekScoped })
            check("active 3P weekly is weekScoped with scope 'Claude & GPT'",
                  scopedWeek?.scope == "Claude & GPT" && scopedWeek?.shortWindowLabel == "7d Claude & GPT")
            check("active 3P weekly remaining 0.6 maps to 40% used",
                  abs((scopedWeek?.consumedPercent ?? -1) - 40.0) < 0.01)
            let scoped5h = reply.windows.first(where: { $0.kind == .other })
            check("active 3P 5h keeps unique displayName and shortWindowLabel",
                  scoped5h?.displayName == "Claude & GPT 5h" && scoped5h?.shortWindowLabel == "Claude & GPT 5h")
            let labels = Set(reply.windows.map(\.shortWindowLabel))
            check("all four windows have distinct history keys", labels.count == 4)
        } else {
            check("active 3P fixture parses as reply", false)
        }

        // 3. Leading log noise before JSON object and clamping out-of-range values.
        let noisy = """
        I1207 16:40:00 server.go:100] Starting check
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-5h","window":"5h","remaining_fraction":1.2},
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":-0.1}
          ]}
        ]}}}
        """
        if case .reply(let reply) = AntigravityCLI.parse(stdout: Data(noisy.utf8)) {
            check("leading non-JSON lines are skipped", reply.windows.count == 2)
            check("remaining_fraction > 1 clamps to 0% used", reply.windows.first?.consumedPercent == 0)
            check("remaining_fraction < 0 clamps to 100% used", reply.windows.last?.consumedPercent == 100)
        } else {
            check("noisy stdout parses as reply", false)
        }

        // 4. Sign-out detection and failure fallback.
        let signedOut = AntigravityCLI.parse(stdout: Data(), stderr: "Error: user is not signed in", exitStatus: 1)
        check("stderr auth error yields .notSignedIn", signedOut == .notSignedIn)

        let statusError = AntigravityCLI.parse(stdout: Data("{\"status\":\"ERROR\",\"error\":\"Unauthenticated: please log in\"}".utf8), exitStatus: 1)
        check("JSON auth error yields .notSignedIn", statusError == .notSignedIn)

        let genericFailure = AntigravityCLI.parse(stdout: Data(), stderr: "dial tcp: i/o timeout", exitStatus: 1)
        if case .failed = genericFailure {
            check("network failure yields .failed", true)
        } else {
            check("network failure yields .failed", false)
        }

        // 5. GeminiProvider.interpret state transitions (without touching real cache).
        GeminiProvider.lastVerdict.clear()
        let cached = ProviderUsage(providerID: "gemini",
                                   displayName: "Gemini",
                                   windows: [UsageWindow(label: "Session", usedPercent: 25, windowMinutes: 300, kind: .session)])
        let onFailure = GeminiProvider.interpret(.failed("offline"), cached: cached, recordResult: false)
        check("transient failure preserves cached reading",
              onFailure.windows.count == 1 && onFailure.windows.first?.consumedPercent == 25)

        let onSignedOut = GeminiProvider.interpret(.notSignedIn, cached: cached, recordResult: false)
        check("notSignedIn drops cached windows and flags needsSetup",
              onSignedOut.windows.isEmpty && onSignedOut.needsSetup)

        let onMissing = GeminiProvider.interpret(.notInstalled, cached: cached, recordResult: false)
        check("notInstalled flags needsSetup", onMissing.windows.isEmpty && onMissing.needsSetup)

        // 5b. Authoritative empty reply stores empty verdict; signed-out verdict expires / invalidates.
        let emptyReply = AntigravityCLI.UsageReply(windows: [], plan: nil, extras: [], groupNames: [], elapsed: 0)
        let onEmpty = GeminiProvider.interpret(.reply(emptyReply), cached: cached, recordResult: false)
        check("authoritative empty reply replaces old windows and retains empty verdict",
              onEmpty.windows.isEmpty && GeminiProvider.lastVerdict.value?.windows.isEmpty == true)

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let mtime0 = Date(timeIntervalSince1970: 1_799_999_000)
        GeminiProvider.lastVerdict.set(GeminiProvider().notSignedIn(),
                                       signedOut: true,
                                       now: t0,
                                       stateModifiedAt: mtime0)
        check("fresh signed-out verdict is active immediately",
              GeminiProvider.lastVerdict.isNotSignedIn(now: t0.addingTimeInterval(10), stateModifiedAt: mtime0))
        check("signed-out verdict clears when state file mtime advances",
              !GeminiProvider.lastVerdict.isNotSignedIn(now: t0.addingTimeInterval(10),
                                                        stateModifiedAt: mtime0.addingTimeInterval(5)))
        GeminiProvider.lastVerdict.set(GeminiProvider().notSignedIn(),
                                       signedOut: true,
                                       now: t0,
                                       stateModifiedAt: mtime0)
        check("signed-out verdict expires after TTL",
              !GeminiProvider.lastVerdict.isNotSignedIn(
                  now: t0.addingTimeInterval(GeminiProvider.VerdictBox.signedOutTTL + 1),
                  stateModifiedAt: mtime0))

        // 6. Optional plan field and Antigravity conversation parsing / session mapping.
        let withPlan = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"plan":"pro","groups":[
          {"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h","remaining_fraction":0.9}]}
        ]}}}
        """
        if case .reply(let reply) = AntigravityCLI.parse(stdout: Data(withPlan.utf8)) {
            check("optional plan field maps via PlanName.display", reply.plan == "Pro")
        } else {
            check("optional plan fixture parses as reply", false)
        }

        let convTable = """
        Saved conversations: 3 (total 8.1 MB)

        ID                                    SIZE      MODIFIED          STATUS  TITLE
        6aa2d0fd-7ee8-4525-aaf4-dceb4131c88d  928.0 KB  2026-12-07 14:35  idle    Old idle task
        ad14c8c2-dad8-42f5-8acf-c16e1f5b2929  416.0 KB  2026-12-08 04:00  idle    (untitled)
        a18deae4-a4ae-45e6-acbe-03cc6a1d3dc6  800.0 KB  2026-12-08 05:00  active  Idle open chat
        edcccd1c-afcd-4d7a-9556-95cde108b89d  7.0 MB    2026-12-08 05:49  active  Live coding session
        """
        let utc = TimeZone(secondsFromGMT: 0)!
        let convs = AntigravityCLI.parseConversations(stdout: convTable, timeZone: utc)
        check("conversation table parses all 4 rows", convs.count == 4)
        check("(untitled) falls back to Antigravity session",
              convs.first(where: { $0.id == "ad14c8c2-dad8-42f5-8acf-c16e1f5b2929" })?.title == "Antigravity session")

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = utc
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let fakeNow = formatter.date(from: "2026-12-08 05:50")!
        let sessions = SessionScanner.antigravitySessions(convs, now: fakeNow)
        check("old idle (>12h) is dropped, leaving 3 sessions", sessions.count == 3)
        check("recently active session (<90s) maps to .working",
              sessions.first(where: { $0.id == "edcccd1c-afcd-4d7a-9556-95cde108b89d" })?.activity == .working)
        check("older active session (>=90s) maps to .waiting",
              sessions.first(where: { $0.id == "a18deae4-a4ae-45e6-acbe-03cc6a1d3dc6" })?.activity == .waiting)
        check("recent idle session (<12h) maps to .ended",
              sessions.first(where: { $0.id == "ad14c8c2-dad8-42f5-8acf-c16e1f5b2929" })?.activity == .ended)

        let sessionCache = AntigravitySessionCache()
        sessionCache.store(convs, at: fakeNow)
        check("session cache returns conversations while fresh",
              sessionCache.current(now: fakeNow.addingTimeInterval(AntigravitySessionCache.maxAge - 1),
                                   refresh: false).conversations.count == 4)
        let expired = sessionCache.current(now: fakeNow.addingTimeInterval(AntigravitySessionCache.maxAge + 1),
                                           refresh: false)
        check("session cache expires stale liveness past maxAge",
              expired.conversations.isEmpty && expired.fetchedAt == nil)

        GeminiProvider.lastVerdict.clear()
        GeminiProvider.throttle.reset()

        print(failures == 0 ? "Gemini provider checks passed." : "\(failures) Gemini provider checks failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
