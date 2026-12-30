import SwiftUI

/// The filled length is always the printed percentage, including in Remaining
/// mode. A forecast has its own caption and never takes away from that fill.
struct PlanMeter: View {
    let window: UsageWindow
    let color: Color
    @Environment(\.usageDisplayMode) private var mode

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(HP.track)
                .overlay(alignment: .leading) {
                    if let share = window.fillShare(mode), share > 0 {
                        Capsule().fill(window.isCritical ? HP.amber : color)
                            .frame(width: geo.size.width * share)
                    }
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

extension UsageWindow {
    func resetCaption(now: Date) -> String? {
        guard let resetsAt else { return nil }
        let duration = resetsAt.timeIntervalSince(now)
        return duration <= 0 ? "resets now" : "resets in \(Fmt.duration(duration))"
    }
}

struct PlanWindowRow: View {
    let reading: WindowReading
    let color: Color
    let now: Date
    let stale: Bool
    let selected: Bool
    let compact: Bool
    let inspect: () -> Void
    @Environment(\.usageDisplayMode) private var mode
    private var window: UsageWindow { reading.window }

    private var forecast: String? {
        guard !stale, let consumed = window.consumedPercent, consumed < 100,
              window.resetsAt.map({ $0 > now }) ?? true else { return nil }
        if reading.alarming { return reading.compact.prefix(1).uppercased() + reading.compact.dropFirst() }
        guard reading.projected > 0, let share = reading.share else { return nil }
        let landing = mode == .used ? share + reading.projected : share
        return "Estimated at reset · \(Fmt.percent(landing * 100)) \(mode.unit)"
    }

    private var helpText: String {
        if compact, let forecast { return forecast }
        return "Show \(window.displayName) usage history"
    }

    var body: some View {
        if stale {
            label
        } else {
            Button(action: inspect) { label }
                .buttonStyle(RowButtonStyle())
                .help(helpText)
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    @ViewBuilder
    private var label: some View {
        if compact {
            // Keep all limits selectable in the multi-provider overview.
            // Detailed forecasts stay one click away, with warnings here too.
            HStack(spacing: 7) {
                Text(window.displayName)
                    .font(.system(size: CT.body, weight: .medium)).foregroundStyle(HP.text)
                    .layoutPriority(1)
                if let reset = window.resetCaption(now: now) {
                    Text(reset).font(.system(size: CT.caption)).foregroundStyle(HP.text3)
                }
                Spacer(minLength: 0)
                if !stale, reading.alarming, let forecast {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 10)).foregroundStyle(HP.amber)
                        .accessibilityLabel(forecast)
                }
                PlanMeter(window: window, color: color).frame(width: 56).opacity(stale ? 0.55 : 1)
                Text(window.percent(mode).map { "\(Fmt.percent($0)) \(mode.unit)" } ?? "—")
                    .monospacedDigit().font(.system(size: CT.body, weight: .semibold))
                    .foregroundStyle(window.isCritical ? HP.amber : HP.text)
                    .frame(width: 69, alignment: .trailing)
            }
            .lineLimit(1)
            .frame(minHeight: 22)
            .accessibilityElement(children: .combine)
        } else {
            detailedLabel
        }
    }

    private var detailedLabel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if selected {
                    Image(systemName: "chart.bar.fill").foregroundStyle(color)
                        .font(.system(size: 10)).accessibilityHidden(true)
                }
                Text(window.displayName)
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(HP.text)
                if let reset = window.resetCaption(now: now) {
                    Text("·  \(reset)")
                        .font(.system(size: CT.caption)).foregroundStyle(HP.text3)
                }
                Spacer(minLength: 0)
                Text(window.percent(mode).map { "\(Fmt.percent($0)) \(mode.unit)" } ?? "—")
                    .monospacedDigit().font(.system(size: CT.title, weight: .semibold))
                    .foregroundStyle(window.isCritical ? HP.amber : HP.text)
                    .fixedSize()
            }
            .lineLimit(1)
            PlanMeter(window: window, color: color).opacity(stale ? 0.55 : 1)
            if let forecast {
                HStack(spacing: 5) {
                    Image(systemName: reading.alarming ? "exclamationmark.triangle" : "chart.line.uptrend.xyaxis")
                        .accessibilityHidden(true)
                    Text(forecast)
                }
                .font(.system(size: CT.caption))
                .foregroundStyle(reading.alarming ? HP.amber : HP.text2)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Percentage points observed between successive readings, in five-minute
/// intervals. A nil interval has no comparable readings. It differs from a
/// measured zero, which draws a short baseline. Never bridge sleep or a reset.
struct PlanActivitySeries {
    static let bucketCount = 18
    static let interval: TimeInterval = 5 * 60
    static let span = Double(bucketCount) * interval
    let start: Date
    let bins: [Double?]

    init(samples: [UsageSample], now: Date) {
        start = now.addingTimeInterval(-Self.span)
        var bins = Array<Double?>(repeating: nil, count: Self.bucketCount)
        var previous: UsageSample?
        var peak = 0.0
        for sample in samples where sample.time >= start && sample.time <= now {
            defer { previous = sample }
            let value = sample.consumedPercent
            guard let previous, sample.time > previous.time,
                  sample.time.timeIntervalSince(previous.time) <= 2 * Self.interval,
                  peak - value <= UsageHistoryStore.resetDrop else {
                peak = value
                continue
            }
            // Do not count small corrections followed by a rebound as spend.
            let index = min(Self.bucketCount - 1, Int(sample.time.timeIntervalSince(start) / Self.interval))
            bins[index] = (bins[index] ?? 0) + max(0, value - peak)
            peak = max(value, peak)
        }
        self.bins = bins
    }

    var total: Double? {
        let observed = bins.compactMap { $0 }
        return observed.isEmpty ? nil : observed.reduce(0, +)
    }
}

struct PlanActivity: View {
    let window: UsageWindow
    let providerID: String
    let history: UsageHistoryStore
    let now: Date
    @State private var hovered: Int?

    var body: some View {
        let samples = history.samples(providerID: providerID, windowLabel: window.shortWindowLabel,
                                      since: now.addingTimeInterval(-PlanActivitySeries.span))
        let series = PlanActivitySeries(samples: samples, now: now)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("\(window.displayName) activity")
                    .font(.system(size: CT.title, weight: .semibold)).foregroundStyle(HP.text)
                Spacer(minLength: 4)
                Text(caption(series))
                    .font(.system(size: CT.caption)).monospacedDigit().foregroundStyle(HP.text2)
            }
            .lineLimit(1)
            if series.total != nil {
                bars(series)
                HStack {
                    Text("90 min ago")
                    Spacer()
                    Text("Now")
                }
                .font(.system(size: CT.caption)).foregroundStyle(HP.text3)
            } else {
                Text("Waiting for more readings to show changes over time.")
                    .font(.system(size: CT.caption)).foregroundStyle(HP.text2)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(window.displayName) activity in the last 90 minutes")
        .accessibilityValue(series.total.map { "\(points($0)) observed" } ?? "Waiting for readings")
        .help("Changes in plan usage per 5 minutes, in percentage points. Gaps indicate missing readings or a reset.")
    }

    private func points(_ value: Double) -> String {
        if value > 0 && value < 0.05 { return "<0.1 pts" }
        let text = value.formatted(.number.precision(.fractionLength(0...1)))
        return "\(text) \(text == "1" ? "pt" : "pts")"
    }

    private func caption(_ series: PlanActivitySeries) -> String {
        guard let total = series.total else { return "Last 90 min" }
        guard let hovered else { return "\(points(total)) used" }
        let start = series.start.addingTimeInterval(Double(hovered) * PlanActivitySeries.interval)
        let time = start.formatted(.dateTime.hour().minute())
        return "\(time) · \(series.bins[hovered].map(points) ?? "No reading")"
    }

    private func bars(_ series: PlanActivitySeries) -> some View {
        let top = max(0.01, series.bins.compactMap { $0 }.max() ?? 0)
        let color = ProviderIdentity.identity(for: providerID).accent
        return GeometryReader { geo in
            let step = geo.size.width / CGFloat(series.bins.count)
            Canvas { context, size in
                for (i, bin) in series.bins.enumerated() {
                    guard let bin else { continue }
                    let height = max(2, size.height * bin / top)
                    let rect = CGRect(x: (CGFloat(i) + 0.18) * step, y: size.height - height,
                                      width: step * 0.64, height: height)
                    let selected = hovered == i || (hovered == nil && i == series.bins.count - 1 && bin > 0)
                    let fill = selected ? color : (bin > 0 ? HP.text2 : HP.track)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(fill))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase, step > 0 {
                    hovered = min(series.bins.count - 1, max(0, Int(point.x / step)))
                } else {
                    hovered = nil
                }
            }
        }
        .frame(height: 40)
    }
}
