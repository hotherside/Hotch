import SwiftUI

// MARK: - Hotch (home)

/// Home: usage, the Mac's three vitals and the desk tools at a glance. Each
/// block leads to its tab; the only thing that ever pushes in above them is a
/// session waiting on you, because a blocked agent is the most actionable
/// thing Hotch knows.
struct CompactHome: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var system: SystemMonitor
    @ObservedObject var focus: FocusStore
    @ObservedObject var clipboard: ClipboardStore
    let now: Date
    let nav: SectionNav

    private var needing: [AgentSession] { sessionStore.sessions.filter { $0.activity == .needsInput } }

    private var sessionsLabel: String {
        let live = sessionStore.sessions.filter { $0.activity <= .shell }.count
        return live == 0 ? "Sessions" : "\(live) session\(live == 1 ? "" : "s")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(needing.prefix(2)) { session in
                NeedsYouLine(session: session) { nav.jump(session) }
            }
            BlockHeading(title: "AI usage", link: sessionsLabel) { nav.go(.ai) }
            usage
            CardRule().padding(.top, 3)
            BlockHeading(title: "This Mac") { nav.go(.mac) }
            HomeMacTiles(system: system, nav: nav)
            CardRule().padding(.top, 3)
            BlockHeading(title: "Desk") { nav.go(.desk) }
            HomeDesk(focus: focus, clipboard: clipboard, now: now, nav: nav)
        }
    }

    @ViewBuilder
    private var usage: some View {
        if store.usages.isEmpty {
            Button(action: nav.openSettings) {
                HStack {
                    Text("No AI accounts connected yet").font(.system(size: CT.body, weight: .semibold))
                    Spacer()
                    Text("Settings").font(.system(size: CT.caption)).foregroundStyle(HP.text3)
                }
                .padding(.horizontal, 10).frame(height: 40)
            }
            .buttonStyle(TileButtonStyle(radius: 12))
        } else {
            VStack(spacing: 2) {
                ForEach(store.usages) { usage in
                    Button {
                        if usage.needsSetup { nav.openSettings() }
                        else { nav.inspectUsage(usage.providerID, usage.tightestWindow?.shortWindowLabel) }
                    } label: {
                        HomeUsageTile(usage: usage, now: now)
                    }
                    .buttonStyle(RowButtonStyle())
                    .help(usage.needsSetup ? "Open Settings" : "Show \(usage.displayName) usage and sessions")
                }
            }
        }
    }
}

/// One keyboard and pointer target for the whole section heading.
struct BlockHeading: View {
    let title: String
    var link: String = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: CT.title, weight: .semibold))
                    .foregroundStyle(HP.text)
                Spacer(minLength: 4)
                if !link.isEmpty { Text(link).font(.system(size: CT.caption)) }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(HP.text3)
            .padding(.horizontal, 2).frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .combine)
    }
}

/// The one line home gives a session that is waiting on you.
struct NeedsYouLine: View {
    let session: AgentSession
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: "hand.raised").foregroundStyle(HP.amber)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    (Text("Needs you").fontWeight(.semibold).foregroundColor(HP.amber)
                        + Text("  \u{00B7}  \(session.name)").foregroundColor(HP.text))
                        .font(.system(size: CT.body))
                        .lineLimit(1)
                    if let ask = session.step?.command ?? session.step?.label ?? session.waitingFor {
                        Text(ask)
                            .font(.system(size: 10.5, design: session.step?.command == nil ? .default : .monospaced))
                            .foregroundStyle(HP.text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HP.amber).accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HP.amber.opacity(0.095)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .modifier(KeyboardFocusRing(radius: 12))
        .help(session.waitingFor ?? "Go to the session")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(session.surface ?? "the session’s app")")
    }
}

extension ProviderUsage {
    /// The same constraint drives the tab, the home row and the initial chart.
    var tightestWindow: UsageWindow? {
        windows.max { ($0.consumedPercent ?? -1) < ($1.consumedPercent ?? -1) }
    }
}

struct HomeUsageTile: View {
    let usage: ProviderUsage
    let now: Date
    @Environment(\.usageDisplayMode) private var mode

    var body: some View {
        let brand = ProviderIdentity.identity(for: usage.providerID)
        let window = usage.needsSetup ? nil : usage.tightestWindow
        let stale = !usage.needsSetup && usage.isStale(now: now)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                BrandMark(kind: brand.mark, size: 15, tint: brand.accent)
                    .accessibilityHidden(true)
                Text(usage.displayName)
                    .font(.system(size: CT.title, weight: .medium)).foregroundStyle(HP.text)
                Text(stale ? "Out of date" : caption(window))
                    .font(.system(size: CT.caption)).foregroundStyle(stale ? HP.amber : HP.text3)
                Spacer(minLength: 1)
                Text(value(window))
                    .font(.system(size: CT.title, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(window?.isCritical == true || usage.needsSetup ? HP.amber : HP.text)
                    .fixedSize()
            }
            .lineLimit(1)
            if let window {
                PlanMeter(window: window, color: brand.accent)
                    .opacity(stale ? 0.55 : 1)
            }
        }
        .padding(.horizontal, 2).padding(.vertical, 6)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func value(_ window: UsageWindow?) -> String {
        if usage.needsSetup { return "Set up" }
        if let window {
            return window.percent(mode).map { "\(Fmt.percent($0)) \(mode.unit)" } ?? "No reading"
        }
        if let balance = usage.balance { return Fmt.money(balance.amount, currency: balance.currency) }
        return "No reading"
    }

    private func caption(_ window: UsageWindow?) -> String {
        if usage.needsSetup { return usage.detail ?? "Finish in Settings" }
        if let window {
            return [window.displayName, window.resetCaption(now: now)]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return usage.balance == nil ? (usage.detail ?? "") : "credit left"
    }
}

/// CPU, memory and thermals: the three readings worth a glance.
struct HomeMacTiles: View {
    @Environment(\.usageDisplayMode) private var mode
    @ObservedObject var system: SystemMonitor
    let nav: SectionNav

    var body: some View {
        HStack(spacing: 0) {
            if let snap = system.latest {
                reading(mode.cpuLabel, "\(SysFmt.percent(mode.meterPercent(snap.cpu.total)))%", leading: 0) { nav.openDetail(.cpu) }
                Divider().frame(height: 25)
                reading(mode.memoryLabel, snap.memory.totalBytes > 0 ? "\(SysFmt.percent(mode.meterPercent(snap.memory.usedPercent)))%" : "—",
                        tint: snap.memory.pressure == .normal ? HP.text : HP.pressure(snap.memory.pressure)) {
                    nav.openDetail(.memory)
                }
                Divider().frame(height: 25)
                let thermal = Thermals(snap.thermal)
                reading("Thermals", thermal.value, tint: thermal.color) { nav.go(.mac) }
                    .help(thermal.caption)
            } else {
                Text("Waiting for readings").font(.system(size: CT.body)).foregroundStyle(HP.text2)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
        }
        .padding(.horizontal, 2)
    }

    private func reading(_ label: String, _ value: String, tint: Color = HP.text, leading: CGFloat = 14,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: CT.caption)).foregroundStyle(HP.text2)
                Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(tint).lineLimit(1)
            }
            .padding(.vertical, 3)
            .padding(.leading, leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .combine)
    }

    /// The part most over its own limits (a battery is hot far sooner than a
    /// core), so this tile and the Mac tab's thermals never disagree.
    private struct Thermals {
        let value: String
        let caption: String
        let color: Color

        init(_ thermal: ThermalReading) {
            func level(_ c: ComponentTemp) -> Int { c.tempC >= c.hotAt ? 2 : (c.tempC >= c.warmAt ? 1 : 0) }
            let worst = thermal.components.max {
                (level($0), $0.tempC) < (level($1), $1.tempC)
            }
            let severity = max(worst.map(level) ?? 0,
                               thermal.state == .critical ? 2 : (thermal.state == .serious ? 1 : 0))
            value = SysFmt.temp(worst?.tempC ?? thermal.cpuTempC) ?? SysFmt.thermal(thermal.state)
            color = severity == 2 ? HP.red : (severity == 1 ? HP.amber : HP.text)
            if severity > 0, let worst {
                caption = "\(worst.name) \(severity == 2 ? "hot" : "warm")"
            } else if let top = thermal.fans.map(\.rpm).max() {
                caption = top < 100 ? "fans off" : "fans on"
            } else {
                caption = worst?.name ?? "no sensors"
            }
        }
    }
}

/// Focus started in one click, and the last two things copied.
struct HomeDesk: View {
    @ObservedObject var focus: FocusStore
    @ObservedObject var clipboard: ClipboardStore
    let now: Date
    let nav: SectionNav

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            focusRow
            if clipboard.enabled, !clipboard.items.isEmpty {
                CardRule().padding(.vertical, 2)
                ClipboardRows(clipboard: clipboard, now: now, limit: 2)
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var focusRow: some View {
        if focus.isRunning, let readout = FocusDisplay.readout(focus, now: now) {
            Button { nav.go(.desk) } label: {
                HStack(spacing: 8) {
                    Image(systemName: focus.isPaused ? "pause.fill" : "timer").foregroundStyle(HP.text2)
                    Text(FocusDisplay.runCaption(focus) ?? "Focus").foregroundStyle(HP.text)
                    Spacer(minLength: 4)
                    Text(readout.value).font(.system(size: CT.title, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(readout.caption).foregroundStyle(HP.text3)
                }
                .font(.system(size: CT.body))
                .padding(.horizontal, 2).frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
        } else {
            HStack(spacing: 5) {
                Image(systemName: "timer").foregroundStyle(HP.text2).accessibilityHidden(true)
                Text("Focus").font(.system(size: CT.body, weight: .semibold)).foregroundStyle(HP.text)
                Spacer(minLength: 4)
                ForEach(FocusSetup.durations, id: \.self) { minutes in
                    chip("\(minutes)m", help: "Start a \(minutes) minute timer") {
                        focus.start(minutes: minutes, now: now)
                    }
                }
                chip(nil, help: "Start a stopwatch") { focus.start(minutes: nil, now: now) }
            }
            .padding(.horizontal, 2).frame(height: 30)
        }
    }

    private func chip(_ title: String?, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let title { Text(title) } else { Image(systemName: "stopwatch") }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(HP.text)
            .padding(.horizontal, title == nil ? 7 : 9)
            .frame(height: 24)
            .background(Capsule(style: .continuous).fill(HP.tile))
            .overlay(Capsule(style: .continuous).strokeBorder(HP.stroke, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(KeyboardFocusRing(radius: 12))
        .help(help)
        .accessibilityLabel(help)
    }

}

/// Copied text as short rows: click one to copy it again.
struct ClipboardRows: View {
    @ObservedObject var clipboard: ClipboardStore
    let now: Date
    var limit: Int = ClipboardStore.maxItems
    @State private var copiedID: Int?
    // Only mount the previews on demand, including their VoiceOver labels.
    // A new visit to Home or Desk starts closed.
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { revealed.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                    Text(revealed ? "Hide clipboard" : "Show clipboard")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(revealed ? 90 : 0))
                }
                .font(.system(size: CT.body, weight: .medium))
                .foregroundStyle(HP.text2)
                .padding(.horizontal, 2).frame(height: 30)
            }
            .buttonStyle(RowButtonStyle())
            if revealed {
                ForEach(clipboard.items.prefix(limit)) { item in
                    row(item)
                }
            }
        }
    }

    private func row(_ item: ClipboardItem) -> some View {
        Button {
            clipboard.copyBack(item)
            copiedID = item.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if copiedID == item.id { copiedID = nil }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 11)).foregroundStyle(HP.text3)
                    .accessibilityHidden(true)
                Text(item.preview).font(.system(size: CT.body)).foregroundStyle(HP.text)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text(copiedID == item.id ? "copied" : (Fmt.ago(item.copiedAt, now: now) ?? ""))
                    .font(.system(size: CT.caption, weight: copiedID == item.id ? .semibold : .regular))
                    .foregroundStyle(copiedID == item.id ? HP.amber : HP.text3)
                    .fixedSize()
            }
            .padding(.horizontal, 6).frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .help(ClipboardDisplay.tooltip(for: item))
        .accessibilityLabel("Copy \(item.preview)")
    }
}

// MARK: - AI

/// Every provider with its plan windows, and the sessions running on it
/// nested beneath: usage and the work spending it, in one place.
struct CompactAITab: View {
    @ObservedObject var store: UsageStore
    let sessions: [AgentSession]
    let history: UsageHistoryStore
    let now: Date
    let nav: SectionNav

    let inspected: ProviderUsage?
    let windowLabel: String?

    /// Providers in the store's order, then any provider with sessions but no
    /// usage reading (Codex running with usage switched off, say).
    private var groups: [String] {
        if let inspected { return [inspected.providerID] }
        var ids = store.usages.map(\.providerID)
        for session in sessions where !ids.contains(session.providerID) {
            ids.append(session.providerID)
        }
        return ids
    }

    var body: some View {
        let groups = self.groups
        let compact = groups.count >= 3
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            if groups.isEmpty {
                Text("No AI accounts switched on").font(.system(size: CT.body, weight: .semibold))
                Text("Claude Code, Codex and Antigravity sessions appear here as they run.")
                    .font(.system(size: CT.caption)).foregroundStyle(HP.text3)
                Button("Connect an account", action: nav.openSettings).buttonStyle(PillButtonStyle())
            }
            ForEach(groups, id: \.self) { id in
                if id != groups.first { CardRule().padding(.vertical, compact ? 1 : 3) }
                ProviderGroup(usage: store.usages.first { $0.providerID == id }, providerID: id,
                              sessions: sessions.filter { $0.providerID == id },
                              history: history, now: now, nav: nav,
                              inspecting: inspected != nil, windowLabel: windowLabel, compact: compact)
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 7)
    }
}

struct ProviderGroup: View {
    let usage: ProviderUsage?
    let providerID: String
    let sessions: [AgentSession]
    let history: UsageHistoryStore
    let now: Date
    let nav: SectionNav
    @Environment(\.usageDisplayMode) private var mode
    let inspecting: Bool
    let windowLabel: String?
    let compact: Bool
    private var identity: ProviderIdentity { ProviderIdentity.identity(for: providerID) }
    private var name: String { usage?.displayName ?? Fmt.humanize(key: providerID) }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            if !inspecting {
                if let usage {
                    Button { nav.inspectUsage(providerID, usage.tightestWindow?.shortWindowLabel) } label: {
                        header
                    }
                    .buttonStyle(RowButtonStyle())
                    .help("Show \(name) details")
                } else {
                    header
                }
            }
            if let usage { usageBody(usage) }
            if !sessions.isEmpty {
                if !compact { CardRule().padding(.vertical, 3) }
                if inspecting || providerID == "gemini" {
                    Text(providerID == "gemini" ? "Antigravity sessions" : "Sessions")
                        .font(.system(size: CT.title, weight: .semibold)).foregroundStyle(HP.text)
                }
                VStack(spacing: 0) {
                    ForEach(sessions) { session in
                        CardSessionRow(session: session, now: now, compact: compact) { nav.jump(session) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 7) {
            BrandMark(kind: identity.mark, size: 17, tint: identity.accent).accessibilityHidden(true)
            Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(HP.text)
            if let plan = usage.flatMap({ $0.plan ?? (status($0) == nil ? $0.detail : nil) }) {
                Text(plan).font(.system(size: CT.caption)).foregroundStyle(HP.text3).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let usage {
                if !usage.windows.isEmpty && !usage.isStale(now: now) && !usage.needsSetup {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 12)).foregroundStyle(HP.text2)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(HP.text3)
            }
        }
        .frame(minHeight: 25)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func usageBody(_ usage: ProviderUsage) -> some View {
        let selected = usage.windows.first { $0.shortWindowLabel == windowLabel } ?? usage.tightestWindow
        let stale = usage.isStale(now: now) || usage.needsSetup
        VStack(spacing: 1) {
            ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, window in
                let reading = WindowReading(window: window, providerID: providerID, history: history,
                                            now: now, mode: mode)
                PlanWindowRow(reading: reading, color: identity.accent, now: now, stale: stale,
                              selected: inspecting && !stale && window == selected, compact: compact) {
                    nav.inspectUsage(providerID, window.shortWindowLabel)
                }
            }
        }
        if let balance = usage.balance {
            HStack {
                Text("Credit left").foregroundStyle(HP.text2)
                Spacer()
                Text(Fmt.money(balance.amount, currency: balance.currency))
                    .fontWeight(.semibold).monospacedDigit().foregroundStyle(HP.text)
            }
            .font(.system(size: CT.title))
        }
        if let status = status(usage) {
            Text(status).font(.system(size: CT.caption))
                .foregroundStyle(stale ? HP.amber : HP.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        if usage.needsSetup {
            Button(usage.providerID == "claude" ? "Sign in with Claude Code" : "Open Settings",
                   action: usage.providerID == "claude" ? nav.signInClaude : nav.openSettings)
                .buttonStyle(PillButtonStyle(compact: true))
        }
        if !usage.extras.isEmpty {
            Text(usage.extras.joined(separator: " · "))
                .font(.system(size: CT.caption)).foregroundStyle(HP.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        if inspecting, let selected, !stale {
            CardRule().padding(.vertical, 3)
            PlanActivity(window: selected, providerID: providerID, history: history, now: now)
                .id(selected.shortWindowLabel)
        }
    }

    /// The freshness line, only when it warns: setup, a stale reading, or no
    /// reading at all. Otherwise the vendor's detail is the plan's name and
    /// sits beside the provider instead.
    private func status(_ usage: ProviderUsage) -> String? {
        guard usage.needsSetup || usage.isStale(now: now) || (usage.windows.isEmpty && usage.balance == nil)
        else { return nil }
        return usage.freshnessCaption(now: now)
    }
}

/// A session as the AI tab shows it: what it is doing this second, what it
/// wants approved, or where it sits when idle. Click to bring its app forward.
struct CardSessionRow: View {
    let session: AgentSession
    let now: Date
    let compact: Bool
    var action: () -> Void

    @Environment(\.usageDisplayMode) private var mode
    private var identity: ProviderIdentity { ProviderIdentity.identity(for: session.providerID) }
    private var live: Bool { session.activity <= .shell }
    private var needsYou: Bool { session.activity == .needsInput }
    private var canJump: Bool {
        SessionHandoffPolicy.canAttemptHandoff(pid: session.pid, surface: session.surface)
    }

    var body: some View {
        let content = Group {
            if live && (needsYou || session.step != nil || (!compact && session.providerID != "gemini")) {
                liveRow
            } else {
                summaryRow
            }
        }
        .contentShape(Rectangle())

        if canJump {
            Button(action: action) {
                content
            }
            .buttonStyle(RowButtonStyle())
            .help(needsYou ? (session.waitingFor ?? "Go to the session") : "Open in \(session.surface ?? "its app")")
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens \(session.surface ?? "the session’s app")")
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }

    private var liveRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(HP.text)
                    .lineLimit(1)
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                SessionStatusLabel(word: AgentStatus.word(session), dot: dotColor, text: wordColor)
                Text(contextCaption).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(HP.text3)
                    .lineLimit(1)
            }
            .fixedSize()
        }
        .padding(.vertical, 5)
        .frame(minHeight: 44)
    }

    private var summaryRow: some View {
        HStack(spacing: 6) {
            Text(session.name).font(.system(size: CT.body, weight: live ? .medium : .regular))
                .foregroundStyle(live ? HP.text : HP.text2).lineLimit(1)
            Spacer(minLength: 4)
            if live {
                SessionStatusLabel(word: AgentStatus.word(session), dot: dotColor, text: wordColor)
                    .fixedSize()
            }
            Text(live ? contextCaption : [AgentStatus.word(session), Fmt.ago(session.lastEventAt, now: now)]
                    .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 10.5)).foregroundStyle(HP.text3).lineLimit(1).fixedSize()
        }
        .frame(minHeight: compact ? 24 : 28)
    }

    @ViewBuilder
    private var detail: some View {
        if needsYou, let ask = session.step?.command ?? session.step?.label ?? session.waitingFor {
            HStack(spacing: 0) {
                Text(ask)
                    .font(.system(size: 10.5, design: session.step?.command == nil ? .default : .monospaced))
                    .foregroundStyle(HP.text)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .frame(height: 17)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HP.amber.opacity(0.14)))
                Spacer(minLength: 0)
            }
        } else if let step = session.step, !needsYou {
            HStack(spacing: 5) {
                Image(systemName: step.symbol).font(.system(size: 10)).foregroundStyle(HP.text3)
                    .accessibilityHidden(true)
                Text(step.label)
                    .font(.system(size: step.label == step.command ? 10.5 : 11,
                                  design: step.label == step.command ? .monospaced : .default))
                    .foregroundStyle(HP.text2)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let started = step.startedAt {
                    Text(FocusDisplay.clock(now.timeIntervalSince(started)))
                        .font(.system(size: CT.caption)).monospacedDigit().foregroundStyle(HP.text3)
                }
            }
        } else {
            Text([session.projectName.isEmpty ? nil : session.projectName, session.surface]
                    .compactMap { $0 }.joined(separator: " \u{00B7} "))
                .font(.system(size: CT.caption)).foregroundStyle(HP.text3).lineLimit(1)
        }
    }

    private var dotColor: Color { needsYou ? HP.amber : identity.accent }
    private var wordColor: Color { needsYou ? HP.amber : identity.textAccent }

    private var contextCaption: String {
        guard let percent = session.contextPercent(mode) else {
            return SessionDisplay.age(for: session, now: now) ?? ""
        }
        return "\(Fmt.percent(percent)) \(mode == .used ? "context" : "context left")"
    }
}

/// The dot and word keep the state readable without a row of badges.
struct SessionStatusLabel: View {
    let word: String
    let dot: Color
    let text: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(dot).frame(width: 5, height: 5)
            Text(word)
        }
        .font(.system(size: CT.caption, weight: .medium))
        .foregroundStyle(text)
    }
}

// MARK: - Desk

/// The tools you switch on: Focus, the clipboard and Backpack mode.
struct CompactDesk: View {
    @ObservedObject var focus: FocusStore
    @ObservedObject var clipboard: ClipboardStore
    @ObservedObject var backpack: BackpackManager
    let now: Date
    let nav: SectionNav

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PopoverFocusSection(focus: focus, now: now)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Clipboard").font(.system(size: CT.title, weight: .semibold)).foregroundStyle(HP.text)
                    Spacer(minLength: 4)
                    Text(clipboard.enabled ? "memory only" : "off")
                        .font(.system(size: CT.caption)).foregroundStyle(HP.text3)
                }
                .padding(.horizontal, 2)
                Group {
                    if !clipboard.enabled || clipboard.items.isEmpty {
                        Text(clipboard.enabled ? ClipboardDisplay.emptyText : ClipboardDisplay.disabledText)
                            .font(.system(size: CT.caption)).foregroundStyle(HP.text3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6).padding(.vertical, 8)
                    } else {
                        ClipboardRows(clipboard: clipboard, now: now)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            BackpackDiscoveryRow(backpack: backpack, action: nav.openBackpack)
        }
        .padding(.bottom, 9)
    }
}

// MARK: - Update

/// A found update, as a button beside Settings in the footer of every tab:
/// filled violet, the one coloured control down there, so it is seen at a
/// glance without taking the status line's place. It is there only while
/// something is waiting to install.
struct UpdateButton: View {
    let offer: AppUpdater.Offer
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(label)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 6).padding(.trailing, 8)
            .frame(height: 22)
            .background(Capsule(style: .continuous).fill(UpdateButton.violet.opacity(hovering ? 0.86 : 1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .modifier(KeyboardFocusRing(radius: 11))
        .help(help)
        .accessibilityLabel(help)
    }

    /// White on either clears 4.5:1, so the small label stays readable.
    static let violet = Dynamic.color(dark: Dynamic.rgb(0.49, 0.36, 0.93), light: Dynamic.rgb(0.44, 0.30, 0.86))

    private var symbol: String {
        switch offer {
        case .available: return "arrow.down.circle.fill"
        case .ready: return "arrow.clockwise.circle.fill"
        }
    }

    private var label: String {
        switch offer {
        case .available: return "Update"
        case .ready: return "Restart"
        }
    }

    private var help: String {
        switch offer {
        case .available(let version): return "Update to Hotch \(version): see what's new and install it"
        case .ready(let version): return "Restart Hotch now to finish updating to \(version)"
        }
    }
}

// MARK: - Mac warning

extension SystemSnapshot {
    /// The one Mac condition worth a line of its own, most serious first.
    var warning: String? {
        if memory.pressure == .critical { return "Memory pressure is high" }
        if thermal.state == .critical || thermal.state == .serious { return "Mac is running hot" }
        if thermal.components.contains(where: { $0.tempC >= $0.hotAt }) { return "A component is running hot" }
        if memory.pressure == .warning { return "Memory pressure is raised" }
        if thermal.state == .fair || thermal.components.contains(where: { $0.tempC >= $0.warmAt }) {
            return "Mac is running warm"
        }
        if let power, power.hasBattery, !power.isCharging, power.batteryPercent <= 20 {
            return "Battery is low"
        }
        return nil
    }
}
