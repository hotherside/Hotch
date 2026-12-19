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

/// A raised cosine gives the nearest two neighbours 75% and 25% of
/// the extra diameter. At full magnification the ratios are 1, 0.83, 0.5.
struct RailLens: Equatable {
    static let sizes = 0...8
    static let standardSize = 2
    static let levels = 0...8
    static let standardLevel = 6
    static func scale(size: Int) -> CGFloat { CGFloat(8 + size) / 10 }
    static func growth(level: Int) -> CGFloat { CGFloat(level) / 4 }

    var position: CGFloat = 0
    var amount: CGFloat = 0

    /// Time-based easing keeps the same response on 60 Hz and 120 Hz
    /// displays. Enter at the actual pointer, never sweep in from dial zero.
    func following(_ target: CGFloat?, level: Int, elapsed: TimeInterval, limit: CGFloat = .greatestFiniteMagnitude) -> Self {
        let growth = target == nil ? 0 : min(limit, Self.growth(level: level))
        let dt = min(0.05, elapsed)
        func ease(_ from: CGFloat, _ to: CGFloat, _ tau: Double) -> CGFloat {
            let delta = (from - to) * exp(-dt / tau)
            return abs(delta) < 0.001 ? to : to + delta
        }
        // Leave enough time for the idle poll and one display frame.
        // Even from 3×, the tail reaches rest in under 350 ms.
        let next = ease(amount, growth, growth > amount ? 0.049 : 0.045)
        guard next > 0 else { return Self() }
        let cursor = target ?? position
        return Self(position: amount == 0 ? cursor : ease(position, cursor, 0.032), amount: next)
    }

    func growth(at index: Int) -> CGFloat {
        let distance = min(3, abs(CGFloat(index) - position))
        return amount * 0.5 * (1 + cos(distance * .pi / 3))
    }
}

/// The tab stays put. Only its contents move. Measurements are in the
/// unscaled SwiftUI canvas, shared by drawing and AppKit hit testing.
struct RailWave: Equatable {
    static let faceRadius: CGFloat = 16
    static let maxGrowth = RailLens.growth(level: RailLens.levels.upperBound)
    static func diameter(bottom: Bool) -> CGFloat { bottom ? 24 : 27 }

    struct Cell: Equatable {
        let center: CGFloat
        let scale: CGFloat
        let diameter: CGFloat
        var growth: CGFloat { scale - 1 }
        var tuck: CGFloat {
            let x = min(1, growth / 0.45)
            return x * x * (3 - 2 * x)
        }
        // Compensate for the value moving inside the ring. The Size and
        // Magnification controls describe the actual diameter on screen.
        var artworkScale: CGFloat {
            diameter * scale / (diameter + (2 * RailWave.faceRadius - diameter) * tuck)
        }
        var radius: CGFloat { diameter * scale / 2 }
    }

    let cells: [Cell]
    let extensionLength: CGFloat

    private static func extra(_ growth: CGFloat, diameter: CGFloat) -> CGFloat {
        diameter * growth * (0.8 + 0.14 * growth)
    }

    init(lens: RailLens, count: Int, bottom: Bool) {
        let diameter = Self.diameter(bottom: bottom)
        var extra: CGFloat = 0
        cells = (0..<count).map { index in
            let growth = lens.growth(at: index)
            let length = Self.extra(growth, diameter: diameter)
            let center = RailGeometry.center(index, bottom: bottom) + extra + length / 2
            extra += length
            return Cell(center: center, scale: 1 + growth, diameter: diameter)
        }
        extensionLength = extra
    }

    static func canvas(base: CGSize, bottom: Bool, scale: CGFloat = 1) -> CGSize {
        let diameter = diameter(bottom: bottom)
        // The sum of the cosine weights never exceeds three. Keep enough
        // transparent space for the largest sweep and one unscaled name.
        let span = ceil(3 * extra(maxGrowth, diameter: diameter)) + 4
        let lift = diameter * maxGrowth
        return bottom
            ? CGSize(width: base.width + span, height: base.height + lift + 52 / scale)
            : CGSize(width: base.width + lift + 100 / scale, height: base.height + span)
    }

    static func limit(bottom: Bool, base: CGSize, canvas: CGSize) -> CGFloat {
        let room = bottom ? canvas.width - base.width : canvas.height - base.height
        // Three is the upper bound of the cosine sum. On a short screen
        // keep the complete row accessible even at the largest resting size.
        let fullSpan = 3 * extra(maxGrowth, diameter: diameter(bottom: bottom))
        return maxGrowth * min(1, max(0, room / fullSpan))
    }

    /// The backing extends only along the edge. Its depth and the bezel
    /// seam never move. Near a corner, spend the available space inward.
    func offset(bottom: Bool, base: CGSize, canvas: CGSize, anchor: CGFloat) -> CGFloat {
        let margin = bottom ? canvas.width - base.width : canvas.height - base.height
        let limit = max(0, (margin - extensionLength) / 2)
        return min(limit, max(-limit, anchor))
    }

    func position(_ cell: Cell, side: HotchPrefs.EdgeSide, base: CGSize, canvas: CGSize,
                  anchor: CGFloat = 0) -> CGPoint {
        let bottom = side == .bottom
        let margin = bottom ? canvas.width - base.width : canvas.height - base.height
        let along = (margin - extensionLength) / 2 + cell.center +
            offset(bottom: bottom, base: base, canvas: canvas, anchor: anchor)
        let half = (bottom ? base.height : base.width) / 2
        let depth = half + cell.diameter * cell.growth / 2
        switch side {
        case .left: return CGPoint(x: depth, y: along)
        case .right: return CGPoint(x: canvas.width - depth, y: along)
        case .bottom: return CGPoint(x: along, y: canvas.height - depth)
        }
    }

    /// Invert the projected row, including its ends. As the row expands the
    /// pointer crosses the same boundaries as the visible icons. Solving a
    /// monotone function avoids feedback from the previous frame's centres.
    static func cursor(at along: CGFloat, side: HotchPrefs.EdgeSide, count: Int, amount: CGFloat,
                       base: CGSize, canvas: CGSize, anchor: CGFloat) -> CGFloat {
        guard count > 1 else { return 0 }
        let bottom = side == .bottom
        if amount == 0 {
            let margin = bottom ? canvas.width - base.width : canvas.height - base.height
            let value = (along - margin / 2 - anchor - RailGeometry.center(0, bottom: bottom)) / RailGeometry.slot
            return min(CGFloat(count - 1), max(0, value))
        }
        var lo: CGFloat = 0, hi = CGFloat(count - 1)
        for _ in 0..<12 {
            let x = (lo + hi) / 2
            let row = RailWave(lens: RailLens(position: x, amount: amount), count: count, bottom: bottom)
            func center(_ index: Int) -> CGFloat {
                let p = row.position(row.cells[index], side: side, base: base, canvas: canvas, anchor: anchor)
                return bottom ? p.x : p.y
            }
            let i = Int(x)
            let target = center(i) + (center(i + 1) - center(i)) * (x - CGFloat(i))
            if along < target { hi = x } else { lo = x }
        }
        return (lo + hi) / 2
    }

    func contains(_ point: CGPoint, side: HotchPrefs.EdgeSide, base: CGSize, canvas: CGSize,
                  anchor: CGFloat = 0, tracking: Bool = false) -> Bool {
        let bottom = side == .bottom
        let along = bottom ? point.x : point.y
        let depth = bottom ? canvas.height - point.y : side == .right ? canvas.width - point.x : point.x
        let length = (bottom ? base.width : base.height) + extensionLength
        let middle = (bottom ? canvas.width : canvas.height) / 2 +
            offset(bottom: bottom, base: base, canvas: canvas, anchor: anchor)
        guard abs(along - middle) <= length / 2 else { return false }
        let thickness = bottom ? base.height : base.width
        if depth <= thickness { return true }
        // Keep the lens alive between icons, but don't catch clicks there.
        if tracking, let largest = cells.map(\.radius).max(),
           depth <= thickness / 2 - Self.diameter(bottom: bottom) / 2 + largest * 2 + 6 { return true }
        return cells.contains { cell in
            let p = position(cell, side: side, base: base, canvas: canvas, anchor: anchor)
            return hypot(point.x - p.x, point.y - p.y) <= cell.radius + 2.7 * cell.artworkScale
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
