import Foundation

/// Reads Gemini (Google AI) plan usage by asking the Antigravity CLI (`agy`),
/// rather than holding a Google credential of its own.
///
/// ```
/// agy usage --json
/// <- { "status": "SUCCESS",
///      "command": { "name": "usage", "data": {
///        "groups": [
///          { "name": "Gemini Models",
///            "buckets": [
///              { "id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.96, "reset_time": "..." },
///              { "id": "gemini-5h",     "window": "5h",     "remaining_fraction": 0.85, "reset_time": "..." }
///            ] },
///          { "name": "Claude and GPT models", "buckets": [...] }
///        ] } } }
/// ```
///
/// This is account metering and spends no tokens (`input_tokens: 0`,
/// `output_tokens: 0`). Hotch never reads, copies or writes Antigravity's
/// sign-in credentials.
enum AntigravityCLI {
    // MARK: - Locating `agy`

    /// One Antigravity CLI binary on this Mac.
    struct Install: Sendable, Hashable {
        /// What gets executed.
        var url: URL
        /// Symlinks resolved, for display and de-duplication.
        var resolved: URL
        /// Where it came from, in words: "~/.local/bin", "Homebrew".
        var source: String
    }

    /// Every place `agy` is commonly installed, in preferred order.
    ///
    /// Absolute paths, because an `LSUIElement` app launched by the window
    /// server inherits almost no PATH.
    static func installs() -> [Install] {
        let fm = FileManager.default
        let home = FS.home
        let candidates: [(path: String, source: String)] = [
            (home.appendingPathComponent(".local/bin/agy").path, "~/.local/bin"),
            ("/opt/homebrew/bin/agy", "Homebrew"),
            ("/usr/local/bin/agy", "/usr/local"),
            (home.appendingPathComponent(".gemini/antigravity-cli/bin/agy").path, "~/.gemini/antigravity-cli"),
            (home.appendingPathComponent(".antigravity/antigravity/bin/agy").path, "Antigravity"),
            ("/run/current-system/sw/bin/agy", "system"),
        ]

        var seen = Set<String>()
        var found: [Install] = []
        for candidate in candidates where fm.isExecutableFile(atPath: candidate.path) {
            let url = URL(fileURLWithPath: candidate.path)
            let resolved = url.resolvingSymlinksInPath()
            guard seen.insert(resolved.path).inserted else { continue }
            found.append(Install(url: url, resolved: resolved, source: candidate.source))
        }
        return found
    }

    private static let locateLock = NSLock()
    nonisolated(unsafe) private static var located: (install: Install?, at: Date)?

    /// The preferred `agy` install, cached briefly so Settings redraws stay cheap.
    static func locate(maxAge: TimeInterval = 30, now: Date = Date()) -> Install? {
        locateLock.lock()
        if let located, now.timeIntervalSince(located.at) < maxAge {
            locateLock.unlock()
            return located.install
        }
        locateLock.unlock()
        let first = installs().first
        locateLock.lock()
        located = (first, now)
        locateLock.unlock()
        return first
    }

    static var isAvailable: Bool { locate() != nil }

    /// The child runs here, never in a user project folder.
    static let workDirectoryName = "hotch-antigravity"

    static func workDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(workDirectoryName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Usage fetch

    struct UsageReply: Sendable, Equatable {
        var windows: [UsageWindow]
        var extras: [String]
        var groupNames: [String]
        var elapsed: TimeInterval
    }

    enum FetchOutcome: Sendable, Equatable {
        case reply(UsageReply)
        case notInstalled
        case notSignedIn
        case failed(String)
    }

    /// Runs `agy usage --json` and decodes the response. Blocking: call from
    /// `ChildProcess.offPool`.
    static func fetchUsage(install: Install? = nil, timeout: TimeInterval = 12) -> FetchOutcome {
        guard let install = install ?? locate() else { return .notInstalled }

        let started = Date()
        let process = Process()
        process.executableURL = install.url
        process.arguments = ["usage", "--json"]
        process.currentDirectoryURL = workDirectory()
        process.environment = ChildProcess.environment(binary: install.url,
                                                       directory: process.currentDirectoryURL)

        let output = Pipe(), errors = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        let stderr = StderrCollector(pipe: errors)

        do {
            try process.run()
        } catch {
            return .failed("could not start agy: \(error.localizedDescription)")
        }

        let timedOut = TimeoutBox()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                timedOut.mark()
                ChildProcess.stop(process)
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        let stdoutData = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        watchdog.cancel()

        let elapsed = Date().timeIntervalSince(started)
        let stderrText = stderr.text
        if timedOut.isSet {
            return .failed("agy usage timed out after \(Int(timeout))s")
        }

        return parse(stdout: stdoutData,
                     stderr: stderrText,
                     exitStatus: process.terminationStatus,
                     elapsed: elapsed)
    }

    // MARK: - Parsing

    /// Decodes the captured output of `agy usage --json`. Exposed directly so
    /// `--check-gemini` and `--diag` can exercise the real parser on fixtures.
    static func parse(stdout: Data,
                      stderr: String = "",
                      exitStatus: Int32 = 0,
                      elapsed: TimeInterval = 0) -> FetchOutcome {
        let text = String(decoding: stdout, as: UTF8.self)
        guard let root = extractJSONObject(from: text) else {
            let combined = [stderr, text].joined(separator: "\n")
            if looksSignedOut(combined) { return .notSignedIn }
            let detail = combined.split(separator: "\n").last.map(String.init) ?? ""
            if exitStatus != 0 {
                return .failed("agy usage exited \(exitStatus)"
                               + (detail.isEmpty ? "" : " (\(detail.prefix(160)))"))
            }
            return .failed("agy usage returned non-JSON output")
        }

        if let status = JSONWalk.string(root["status"]),
           status.uppercased() != "SUCCESS" {
            let message = JSONWalk.string(root["error"])
                ?? JSONWalk.string(root["response"])
                ?? stderr
            if looksSignedOut(message) { return .notSignedIn }
            let snippet = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed("agy usage status \(status)"
                           + (snippet.isEmpty ? "" : " (\(snippet.prefix(160)))"))
        }

        let command = root["command"] as? [String: Any]
        let data = (command?["data"] as? [String: Any])
            ?? (root["data"] as? [String: Any])
            ?? root
        guard let groups = data["groups"] as? [[String: Any]] else {
            if exitStatus != 0 {
                let combined = [stderr, JSONWalk.string(root["response"]) ?? ""].joined(separator: "\n")
                if looksSignedOut(combined) { return .notSignedIn }
                return .failed("agy usage exited \(exitStatus) without quota groups")
            }
            return .failed("agy usage reply had no quota groups")
        }

        var windows: [UsageWindow] = []
        var seenLabels = Set<String>()
        var groupNames: [String] = []

        func appendUnique(_ window: UsageWindow) {
            guard seenLabels.insert(window.label).inserted else { return }
            windows.append(window)
        }

        for (index, group) in groups.enumerated() {
            let groupName = JSONWalk.string(group["name"]) ?? ""
            if !groupName.isEmpty { groupNames.append(groupName) }
            let buckets = group["buckets"] as? [[String: Any]] ?? []
            let primary = isPrimaryGroup(name: groupName, buckets: buckets, index: index, totalGroups: groups.count)
            let scope = primary ? nil : shortScopeName(for: groupName)

            for bucket in buckets {
                guard let usedPercent = consumedPercent(from: bucket) else { continue }
                let resetsAt = validResetDate(from: bucket["reset_time"] ?? bucket["resets_at"])
                let bucketID = (JSONWalk.string(bucket["id"]) ?? "").lowercased()
                let windowTag = (JSONWalk.string(bucket["window"]) ?? "").lowercased()
                let bucketName = JSONWalk.string(bucket["name"]) ?? ""

                // Secondary pools (such as Antigravity's 3P Claude/GPT quota)
                // report 100% remaining with an epoch-0 reset time when untouched.
                // Keep the Gemini card focused on active windows until spent.
                if !primary && usedPercent < 0.05 && resetsAt == nil {
                    continue
                }

                let window = makeWindow(primary: primary,
                                        scope: scope,
                                        bucketID: bucketID,
                                        windowTag: windowTag,
                                        bucketName: bucketName,
                                        usedPercent: usedPercent,
                                        resetsAt: resetsAt)
                appendUnique(window)
            }
        }

        return .reply(UsageReply(windows: WindowRank.sorted(windows),
                                 extras: [],
                                 groupNames: groupNames,
                                 elapsed: elapsed))
    }

    /// Finds the JSON object in stdout, tolerating leading or trailing log lines.
    static func extractJSONObject(from text: String) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = JSONWalk.object(trimmed) as? [String: Any] {
            return direct
        }
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           start < end,
           let parsed = JSONWalk.object(String(trimmed[start...end])) as? [String: Any] {
            return parsed
        }
        for line in trimmed.split(whereSeparator: \.isNewline).reversed() {
            let candidate = line.trimmingCharacters(in: .whitespaces)
            if candidate.hasPrefix("{"), candidate.hasSuffix("}"),
               let parsed = JSONWalk.object(candidate) as? [String: Any],
               parsed["command"] != nil || parsed["status"] != nil || parsed["groups"] != nil {
                return parsed
            }
        }
        return nil
    }

    private static func isPrimaryGroup(name: String,
                                       buckets: [[String: Any]],
                                       index: Int,
                                       totalGroups: Int) -> Bool {
        if totalGroups == 1 { return true }
        if name.lowercased().contains("gemini") { return true }
        if buckets.contains(where: { (JSONWalk.string($0["id"]) ?? "").lowercased().hasPrefix("gemini") }) {
            return true
        }
        return index == 0 && !name.lowercased().contains("claude") && !name.lowercased().contains("gpt")
    }

    /// "Claude and GPT models" -> "Claude & GPT".
    static func shortScopeName(for groupName: String) -> String {
        var name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(" models") {
            name = String(name.dropLast(" models".count))
        }
        name = name.replacingOccurrences(of: " and ", with: " & ", options: .caseInsensitive)
        return name.isEmpty ? "Other" : name
    }

    private static func consumedPercent(from bucket: [String: Any]) -> Double? {
        if let remaining = JSONWalk.double(bucket["remaining_fraction"]) {
            let clamped = min(1, max(0, remaining))
            return min(100, max(0, (1 - clamped) * 100))
        }
        if let usedFraction = JSONWalk.double(bucket["used_fraction"]) {
            return min(100, max(0, usedFraction * 100))
        }
        if let usedPercent = JSONWalk.double(bucket["used_percent"]) {
            return min(100, max(0, usedPercent))
        }
        return nil
    }

    /// Antigravity encodes an inactive bucket's reset timestamp as the Unix
    /// epoch (`1970-01-01T00:00:00Z`). Treat that sentinel as absent so the UI
    /// does not print "resets now" on an untouched bucket.
    private static func validResetDate(from raw: Any?) -> Date? {
        guard let date = DateParse.date(from: raw),
              date.timeIntervalSince1970 > 1 else { return nil }
        return date
    }

    private static func makeWindow(primary: Bool,
                                   scope: String?,
                                   bucketID: String,
                                   windowTag: String,
                                   bucketName: String,
                                   usedPercent: Double,
                                   resetsAt: Date?) -> UsageWindow {
        let isFiveHour = windowTag == "5h" || bucketID.hasSuffix("-5h")
            || bucketName.lowercased().contains("five hour")
        let isWeekly = windowTag == "weekly" || windowTag == "week" || windowTag == "7d"
            || bucketID.contains("week") || bucketName.lowercased().contains("weekly")
        let isDaily = windowTag == "daily" || windowTag == "day" || windowTag == "1d"
            || bucketID.contains("day")

        if primary {
            if isFiveHour {
                return UsageWindow(label: "Session",
                                   usedPercent: usedPercent,
                                   resetsAt: resetsAt,
                                   windowMinutes: 300,
                                   kind: .session)
            }
            if isWeekly {
                return UsageWindow(label: "Week",
                                   usedPercent: usedPercent,
                                   resetsAt: resetsAt,
                                   windowMinutes: 7 * 1440,
                                   kind: .week)
            }
            if isDaily {
                return UsageWindow(label: "Day",
                                   usedPercent: usedPercent,
                                   resetsAt: resetsAt,
                                   windowMinutes: 1440,
                                   kind: .day)
            }
            return UsageWindow(label: bucketName.isEmpty ? "Limit" : bucketName,
                               usedPercent: usedPercent,
                               resetsAt: resetsAt,
                               kind: .other)
        }

        let qualifier = scope ?? "Other"
        if isWeekly {
            return UsageWindow(label: "\(qualifier) week",
                               usedPercent: usedPercent,
                               resetsAt: resetsAt,
                               windowMinutes: 7 * 1440,
                               kind: .weekScoped,
                               scope: qualifier)
        }
        if isFiveHour {
            // `windowMinutes` is intentionally omitted here so `displayName` and
            // `shortWindowLabel` keep the scoped label instead of colliding with
            // the primary Gemini "Session" / "5h" series.
            return UsageWindow(label: "\(qualifier) 5h",
                               usedPercent: usedPercent,
                               resetsAt: resetsAt,
                               windowMinutes: nil,
                               kind: .other)
        }
        let suffix = windowTag.isEmpty ? "limit" : windowTag
        return UsageWindow(label: "\(qualifier) \(suffix)",
                           usedPercent: usedPercent,
                           resetsAt: resetsAt,
                           kind: .other)
    }

    private static func looksSignedOut(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "not signed in",
            "not logged in",
            "sign in",
            "log in",
            "unauthenticated",
            "authentication required",
            "credentials not found",
            "no credentials",
        ]
        return markers.contains { lower.contains($0) }
    }
}

/// Thread-safe one-shot flag for the subprocess watchdog.
private final class TimeoutBox: @unchecked Sendable {
    private let lock = NSLock()
    private var tripped = false

    func mark() {
        lock.lock()
        tripped = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tripped
    }
}
