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
    static let endInset: CGFloat = 20
    static let bottomInset: CGFloat = 12
    static var height: CGFloat { endInset * 2 + slot * CGFloat(count) }
    static var bottomWidth: CGFloat { bottomInset * 2 + slot * CGFloat(count) }
    static let taper = endInset
    static let cardGap: CGFloat = 8
    static let screenInset: CGFloat = 6

    static func center(_ index: Int, bottom: Bool = false) -> CGFloat {
        (bottom ? bottomInset : endInset) + slot * (CGFloat(index) + 0.5)
    }

    /// Measure against the stationary slots, never the animated artwork.
    /// The same physical point must keep its target as its neighbours move.
    static func dialPosition(at point: CGPoint, in frame: CGRect, bottom: Bool, count: Int) -> CGFloat? {
        guard count > 0, frame.contains(point) else { return nil }
        let along = bottom ? point.x - frame.minX : frame.maxY - point.y
        let index = (along - center(0, bottom: bottom)) / slot
        guard index >= -0.5, index <= CGFloat(count) - 0.5 else { return nil }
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

/// A continuous lens over the fixed hit targets. The nearest reading grows
/// most, adjacent readings make room, and distant readings retain their size.
struct RailDialHover: Equatable {
    var scale: CGFloat = 1
    var offset: CGSize = .zero

    static let levels = 0...8
    static let standardLevel = 6

    /// Off, then 6–20% on the sides. Reserve room above the marker
    /// and below the label even at the minimum 44pt Dock height.
    static func growth(level: Int, bottom: Bool) -> CGFloat {
        guard level > 0 else { return 0 }
        let side = 0.04 + 0.02 * CGFloat(min(level, levels.upperBound))
        return bottom ? min(0.11, side * 9 / 16) : side
    }

    init(index: Int, position: CGFloat?, bottom: Bool, level: Int) {
        guard let position, level > 0 else { return }
        let growth = Self.growth(level: level, bottom: bottom)
        let distance = CGFloat(index) - position
        // A small plateau keeps the dial steady over its central glyph.
        let t = min(1, max(0, (abs(distance) - 0.16) / 1.02))
        let weight = 1 - t * t * (3 - 2 * t)
        let spread = sin(max(-1, min(1, distance)) * .pi / 2)
        scale += growth * weight
        if bottom {
            let factor = growth / 0.09
            offset = CGSize(width: 1.9 * spread * factor, height: min(1.4, 1.25 * factor) * weight)
        } else {
            offset.height = 3.6 * spread * (growth / 0.16)
        }
    }
}

/// Percentage dials open towards their labels. The marker and fill share
/// the same rounded reading, so changing appearance never changes the value.
struct RailDial {
    static let start: Double = 130
    static let sweep: Double = 280
    let radius: CGFloat
    let fraction: Double?
    var end: Double { Self.start + (fraction ?? 0) * Self.sweep }
    var marker: CGPoint? {
        guard fraction != nil else { return nil }
        let angle = end * .pi / 180
        return CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
    }

    init(share: Double?, bottom: Bool) {
        radius = bottom ? 11.65 : 13.35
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
