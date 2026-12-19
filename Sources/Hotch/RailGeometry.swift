import Foundation
import CoreGraphics

/// Shared geometry for the rail's readouts. Coordinates within a side rail
/// run down from its top; bottom-bar coordinates run from its left.
enum RailGeometry {
    enum Side: CaseIterable { case left, right, bottom }
    static let width: CGFloat = 40
    static let slot: CGFloat = 44
    /// How many readouts the tab shows: Settings chooses them, one slot each.
    /// Written on the main thread when that choice changes, and only then,
    /// so the tab's size never moves with the data it shows.
    nonisolated(unsafe) static var count = 3
    static let maxCount = 5
    static let handleSize = CGSize(width: 8, height: 64)
    // Leave the end values on solid ground when their neighbours spread.
    static let endInset: CGFloat = 26
    static let bottomInset: CGFloat = 12
    static var height: CGFloat { endInset * 2 + slot * CGFloat(count) }
    static var bottomWidth: CGFloat { bottomInset * 2 + slot * CGFloat(count) }
    static let taper: CGFloat = 20
    static let cardGap: CGFloat = 8
    static let screenInset: CGFloat = 6

    static func center(_ index: Int, bottom: Bool = false) -> CGFloat {
        (bottom ? bottomInset : endInset) + slot * (CGFloat(index) + 0.5)
    }

    /// Measure against the stationary slots, never the animated artwork.
    /// The caller checks the visible contour first. Clamp its enlarged
    /// ends to the nearest dial, including the space above a Dock reading.
    static func dialPosition(at point: CGPoint, in frame: CGRect, bottom: Bool, count: Int, scale: CGFloat = 1) -> CGFloat? {
        guard count > 0, scale > 0 else { return nil }
        let along = bottom ? point.x - frame.minX : frame.maxY - point.y
        let index = (along / scale - center(0, bottom: bottom)) / slot
        return min(CGFloat(count - 1), max(0, index))
    }

    /// Reserve the card's largest supported height once when opening, so all
    /// its sections share one attachment point even near the display edges.
    static func cardAttachment(rail: CGRect, visible: CGRect, side: Side, maximumHeight: CGFloat) -> CGFloat {
        if side == .bottom {
            return max(visible.minY + screenInset,
                       min(rail.maxY + cardGap, visible.maxY - screenInset - maximumHeight))
        }
        return min(visible.maxY - screenInset,
                   max(rail.maxY, visible.minY + screenInset + maximumHeight))
    }

    static func cardFrame(size: CGSize, rail: CGRect, visible: CGRect, side: Side, attachment: CGFloat) -> CGRect {
        let desiredX: CGFloat
        switch side {
        case .left: desiredX = rail.maxX + cardGap
        case .right: desiredX = rail.minX - cardGap - size.width
        case .bottom: desiredX = rail.midX - size.width / 2
        }
        let x = max(visible.minX + screenInset, min(desiredX, visible.maxX - screenInset - size.width))
        let y = side == .bottom ? attachment : attachment - size.height
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The convex bridge covers a diagonal journey from any target into the
    /// card, including short pages whose bottom sits above a low rail target.
    /// Unlike the entire bounding rectangle, it drops away from that journey.
    static func hoverBridgeContains(_ point: CGPoint, rail: CGRect, card: CGRect) -> Bool {
        func corners(_ rect: CGRect) -> [CGPoint] {
            [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
             CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        }
        func cross(_ origin: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x)
        }
        let points = (corners(rail.insetBy(dx: -8, dy: -10)) + corners(card.insetBy(dx: -10, dy: -10)))
            .sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        var lower: [CGPoint] = []
        for p in points {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 {
                lower.removeLast()
            }
            lower.append(p)
        }
        var upper: [CGPoint] = []
        for p in points.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 {
                upper.removeLast()
            }
            upper.append(p)
        }
        let hull = Array(lower.dropLast()) + Array(upper.dropLast())
        guard hull.count >= 3 else { return false }
        return hull.indices.allSatisfy { cross(hull[$0], hull[($0 + 1) % hull.count], point) >= 0 }
    }
}

/// A cosine window covers three stationary slots. Integrating the extra
/// width makes both neighbours yield as the pointer travels between them.
struct RailLens: Equatable {
    static let sizes = 0...8
    static let standardSize = 2
    static let levels = 0...8
    static let standardLevel = 6
    static func scale(size: Int) -> CGFloat { CGFloat(8 + size) / 10 }
    static func growth(level: Int) -> CGFloat { CGFloat(level) / 10 }

    var position: CGFloat = 0
    var amount: CGFloat = 0

    /// Time-based easing keeps the same response on 60 Hz and 120 Hz
    /// displays. Enter at the actual pointer, never sweep in from dial zero.
    func following(_ target: CGFloat?, level: Int, elapsed: TimeInterval) -> Self {
        let growth = target == nil ? 0 : Self.growth(level: level)
        let dt = min(0.05, elapsed)
        func ease(_ from: CGFloat, _ to: CGFloat, _ tau: Double) -> CGFloat {
            let delta = (from - to) * exp(-dt / tau)
            return abs(delta) < 0.001 ? to : to + delta
        }
        let next = ease(amount, growth, growth > amount ? 0.049 : 0.060)
        guard next > 0 else { return Self() }
        let cursor = target ?? position
        return Self(position: amount == 0 ? cursor : ease(position, cursor, 0.032), amount: next)
    }

    func growth(at index: Int) -> CGFloat {
        let distance = min(1.5, abs(CGFloat(index) - position))
        return amount * 0.5 * (1 + cos(distance * .pi / 1.5))
    }
}

/// The tab stays put. Only its contents move. Measurements are in the
/// unscaled SwiftUI canvas, shared by drawing and AppKit hit testing.
struct RailWave: Equatable {
    static let faceRadius: CGFloat = 16
    // Tucking the label inside frees up space early in the sweep.
    // Spread neighbours gradually as the larger circles need room.
    static let spacing: CGFloat = 25
    static let maxGrowth = RailLens.growth(level: RailLens.levels.upperBound)
    static let travel: CGFloat = 32

    struct Cell: Equatable {
        let center: CGFloat
        let scale: CGFloat
        var growth: CGFloat { scale - 1 }
        var tuck: CGFloat {
            let x = min(1, growth / 0.30)
            return x * x * (3 - 2 * x)
        }
    }

    let cells: [Cell]
    let extensionLength: CGFloat

    init(lens: RailLens, count: Int, bottom: Bool) {
        var extra: CGFloat = 0
        cells = (0..<count).map { index in
            let growth = lens.growth(at: index)
            let length = Self.spacing * growth * growth / Self.maxGrowth
            let center = RailGeometry.center(index, bottom: bottom) + extra + length / 2
            extra += length
            return Cell(center: center, scale: 1 + growth)
        }
        extensionLength = extra
    }

    static func canvas(base: CGSize, bottom: Bool) -> CGSize {
        // The cosine kernel adds at most 1.5 slots. Include the marker and
        // a little shadow clearance without ever resizing during a sweep.
        let span = ceil(spacing * 1.5 * maxGrowth) + 8
        let depth = ceil(travel * maxGrowth + (faceRadius + 3) * (1 + maxGrowth)) + 6
        return bottom
            ? CGSize(width: base.width + span, height: base.height + depth - 22)
            : CGSize(width: base.width / 2 + depth, height: base.height + span)
    }

    func position(_ cell: Cell, side: HotchPrefs.EdgeSide, base: CGSize, canvas: CGSize) -> CGPoint {
        let bottom = side == .bottom
        let margin = bottom ? canvas.width - base.width : canvas.height - base.height
        let along = (margin - extensionLength) / 2 + cell.center
        let half = (bottom ? base.height : base.width) / 2
        // Even beside an unusually tall Dock the lifted face meets its edge.
        let depth = half + (Self.travel + max(0, half - 22)) * cell.growth
        switch side {
        case .left: return CGPoint(x: depth, y: along)
        case .right: return CGPoint(x: canvas.width - depth, y: along)
        case .bottom: return CGPoint(x: along, y: canvas.height - depth)
        }
    }

    func contains(_ point: CGPoint, side: HotchPrefs.EdgeSide, base: CGSize, canvas: CGSize) -> Bool {
        cells.contains { cell in
            let p = position(cell, side: side, base: base, canvas: canvas)
            return hypot(point.x - p.x, point.y - p.y) <= (Self.faceRadius + 3) * cell.scale
        }
    }
}

/// Percentage dials open towards their labels. The marker and fill share
/// the same rounded reading, so changing appearance never changes the value.
struct RailDial {
    let start: Double
    var sweep: Double { 540 - 2 * start }
    let radius: CGFloat
    let fraction: Double?
    var end: Double { start + (fraction ?? 0) * sweep }
    var marker: CGPoint? {
        guard fraction != nil else { return nil }
        let angle = end * .pi / 180
        return CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
    }

    init(share: Double?, bottom: Bool, tuck: CGFloat = 0) {
        // Part the ends briefly as the number passes through. The marker
        // always uses the same fraction of the available arc.
        start = 130 + 24 * 4 * tuck * (1 - tuck)
        let resting = bottom ? 11.65 : 13.35
        radius = resting + (RailWave.faceRadius - resting) * tuck
        fraction = share.flatMap { $0.isFinite ? (min(1, max(0, $0)) * 100).rounded() / 100 : nil }
    }
}

/// The readouts Settings chose, in order. A running timer's clock takes the
/// last slot while active, including when paused, so the tab never changes
/// size for it. Once the card opens the readouts stay still until closing
/// applies the latest choice and Focus state.
struct RailSlotPolicy {
    enum Target: Hashable, Sendable {
        /// A provider's tightest plan window, around its mark.
        case provider(String)
        case sessions, memory, cpu, focus
    }
    static let standard: [Target] = [.provider("claude"), .sessions, .memory]
    private(set) var targets: [Target] = RailSlotPolicy.standard
    private var wasExpanded = false

    mutating func update(chosen: [Target], focusClock: Bool, focusActive: Bool, expanded: Bool) {
        if !expanded || !wasExpanded {
            var next = Array((chosen.isEmpty ? [.sessions] : chosen).prefix(RailGeometry.maxCount))
            if focusClock && focusActive { next[next.count - 1] = .focus }
            targets = next
        }
        wasExpanded = expanded
    }
}
