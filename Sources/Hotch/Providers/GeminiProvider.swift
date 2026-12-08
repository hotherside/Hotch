import Foundation

/// Gemini (Google AI) plan usage, as the Antigravity CLI (`agy usage --json`)
/// reports it.
///
/// Hotch holds no Google credential. Antigravity already manages the user's
/// Google AI sign-in and exposes account quota directly through `agy usage
/// --json` without sending a prompt or spending tokens.
///
/// | State | Row says | needsSetup |
/// |---|---|---|
/// | No `agy` binary on any probed path | "Antigravity CLI not found" | yes |
/// | `agy` not initialized / signed in | "Sign in to Antigravity CLI once" | yes |
/// | Signed in, read failed or timed out | last good reading, aged, else "usage check unavailable, retrying" | no |
/// | Signed in, answered | the 5h and weekly windows (plus active 3P pools) | no |
struct GeminiProvider: UsageProvider {
    let id = "gemini"
    let displayName = "Gemini"

    /// When false the provider never starts `agy`. Used by `--diag` and the
    /// snapshot renderers so they stay offline and side-effect free.
    var allowRemote: Bool = true

    init(allowRemote: Bool = true) {
        self.allowRemote = allowRemote
    }

    /// Floor between two `agy usage --json` calls. The windows are five hours
    /// and a week long, so polling faster than once a minute adds nothing.
    static let throttle = EndpointThrottle(minimumInterval: 60)

    /// Present once `agy` has been run and initialized on this Mac. Never read
    /// for content — checked only for existence, matching `CodexProvider`.
    static var stateURL: URL {
        FS.home.appendingPathComponent(".gemini/antigravity-cli/installation_id")
    }

    // MARK: - Readiness

    enum Readiness: Equatable {
        case ready
        case cliMissing
        case notSignedIn
    }

    /// Cheap enough for Settings to call on every redraw: binary lookup (cached
    /// for 30s) and one file existence check, no subprocess.
    static func readiness() -> Readiness {
        guard AntigravityCLI.isAvailable else { return .cliMissing }
        if lastVerdict.isNotSignedIn { return .notSignedIn }
        guard FileManager.default.fileExists(atPath: stateURL.path) else { return .notSignedIn }
        return .ready
    }

    func fetch() async -> ProviderUsage? {
        guard allowRemote else {
            if let cached = UsageSnapshotCache.shared.snapshot(for: id) { return cached }
            switch GeminiProvider.readiness() {
            case .cliMissing: return notInstalled()
            case .notSignedIn: return notSignedIn()
            case .ready: return GeminiProvider.lastVerdict.value ?? unavailable()
            }
        }

        guard let install = AntigravityCLI.locate() else {
            return GeminiProvider.lastVerdict.set(notInstalled(), signedOut: false)
        }
        guard FileManager.default.fileExists(atPath: GeminiProvider.stateURL.path) else {
            return GeminiProvider.lastVerdict.set(notSignedIn(), signedOut: true)
        }

        let cached = UsageSnapshotCache.shared.snapshot(for: id)
        guard GeminiProvider.throttle.claim() else {
            return cached ?? GeminiProvider.lastVerdict.value ?? unavailable()
        }

        // Detached off Swift's cooperative pool so a slow reply that lands
        // after UsageStore's 5s timeout still finishes and populates the cache
        // for the next refresh.
        let outcome = await ChildProcess.offPool {
            AntigravityCLI.fetchUsage(install: install)
        }
        return GeminiProvider.interpret(outcome, cached: cached)
    }

    // MARK: - Turning a reply into a row

    /// Shared with `--diag-full` and `--check-gemini`, so diagnostics and tests
    /// exercise the exact row logic the panel draws.
    static func interpret(_ outcome: AntigravityCLI.FetchOutcome,
                          cached: ProviderUsage?,
                          recordResult: Bool = true,
                          now: Date = Date()) -> ProviderUsage {
        let provider = GeminiProvider()
        switch outcome {
        case .notInstalled:
            return lastVerdict.set(provider.notInstalled(), signedOut: false)

        case .notSignedIn:
            throttle.noteSuccess()
            if recordResult { UsageSnapshotCache.shared.clear("gemini") }
            return lastVerdict.set(provider.notSignedIn(), signedOut: true)

        case .failed(let reason):
            hotchLog.log("gemini: \(reason)")
            throttle.noteFailure()
            return cached ?? lastVerdict.value ?? provider.unavailable()

        case .reply(let reply):
            lastVerdict.clear()
            throttle.noteSuccess()
            let usage = ProviderUsage(providerID: provider.id,
                                      displayName: provider.displayName,
                                      windows: WindowRank.sorted(reply.windows),
                                      asOf: now,
                                      detail: reply.windows.isEmpty ? "no plan limits reported" : nil,
                                      extras: reply.extras)
            if recordResult && !usage.windows.isEmpty {
                UsageSnapshotCache.shared.store(usage)
            }
            return usage
        }
    }

    func notInstalled() -> ProviderUsage {
        ProviderUsage(providerID: id,
                      displayName: displayName,
                      windows: [],
                      detail: "Antigravity CLI not found",
                      needsSetup: true)
    }

    func notSignedIn() -> ProviderUsage {
        ProviderUsage(providerID: id,
                      displayName: displayName,
                      windows: [],
                      detail: "Sign in to Antigravity CLI once",
                      needsSetup: true)
    }

    func unavailable() -> ProviderUsage {
        ProviderUsage(providerID: id,
                      displayName: displayName,
                      windows: [],
                      detail: "usage check unavailable, retrying")
    }

    /// The last non-numeric verdict ("not signed in", "not found") so a
    /// throttled refresh repeats it instead of going blank.
    static let lastVerdict = VerdictBox()

    final class VerdictBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: ProviderUsage?
        private var signedOutFlag = false

        var value: ProviderUsage? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }

        var isNotSignedIn: Bool {
            lock.lock()
            defer { lock.unlock() }
            return signedOutFlag
        }

        @discardableResult
        func set(_ usage: ProviderUsage, signedOut: Bool) -> ProviderUsage {
            lock.lock()
            stored = usage
            signedOutFlag = signedOut
            lock.unlock()
            return usage
        }

        func clear() {
            lock.lock()
            stored = nil
            signedOutFlag = false
            lock.unlock()
        }
    }
}
