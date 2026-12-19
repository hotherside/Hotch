import CoreGraphics

/// Positions are always in screen points. Only the visible tab participates
/// in dragging and persistence. The larger lens window is derived from it.
struct RailPlacement {
    typealias Side = HotchPrefs.EdgeSide
    let full: CGRect
    let visible: CGRect
    static let gap: CGFloat = 5
    var dockHeight: CGFloat { max(44, visible.minY - full.minY - 7) }

    func available(_ side: Side) -> CGFloat {
        side == .bottom ? full.width - 2 * Self.gap : visible.height - 2 * RailGeometry.screenInset
    }

    func attached(side: Side, size: CGSize, offset: Double) -> CGRect {
        let bottom = side == .bottom
        let center = bottom ? full.minX + offset * full.width : visible.maxY - offset * visible.height
        return frame(side: side, size: size, center: center, lift: 0)
    }

    func offset(of tab: CGRect, side: Side) -> Double {
        let fraction = side == .bottom ? (tab.midX - full.minX) / full.width : (visible.maxY - tab.midY) / visible.height
        return min(1, max(0, fraction))
    }

    /// Clamp along the edge while moving, so release never has to correct
    /// the tab's height or slide it sideways out of a corner.
    func frame(side: Side, size: CGSize, center: CGFloat, lift: CGFloat) -> CGRect {
        let bottom = side == .bottom
        let start = bottom ? full.minX + Self.gap : visible.minY + RailGeometry.screenInset
        let length = bottom ? size.width : size.height
        let along = start + max(0, min(center - start - length / 2, available(side) - length))
        if bottom {
            return CGRect(x: along, y: full.minY + Self.gap + lift, width: size.width, height: size.height)
        }
        let x = side == .right ? full.maxX - size.width - lift : full.minX + lift
        return CGRect(x: x, y: along, width: size.width, height: size.height)
    }

    func depth(_ point: CGPoint, from side: Side) -> CGFloat {
        switch side {
        case .right: full.maxX - point.x
        case .left: point.x - full.minX
        case .bottom: point.y - full.minY - Self.gap
        }
    }

    func nearest(to point: CGPoint, keeping current: Side) -> Side {
        let nearest = Side.allCases.min { depth(point, from: $0) < depth(point, from: $1) } ?? current
        // A few pixels either side of a diagonal must not flip orientation
        // repeatedly. Moving decisively around a corner still turns the tab.
        return depth(point, from: nearest) + 14 < depth(point, from: current) ? nearest : current
    }

    struct Grab {
        private let along: CGFloat
        private let depth: CGFloat
        private let source: Side

        init(press: CGPoint, tab: CGRect, side: Side, display: RailPlacement) {
            source = side
            along = side == .bottom ? (press.x - tab.minX) / tab.width : (tab.maxY - press.y) / tab.height
            depth = display.depth(press, from: side)
        }

        func frame(at point: CGPoint, side: Side, size: CGSize, display: RailPlacement) -> CGRect {
            let bottom = side == .bottom
            let normal = bottom ? size.height : size.width
            // A raised face can lie outside the resting tab. Keep that
            // initial offset for pickup, but never carry it round a corner.
            let hold = side == source ? depth : normal / 2
            let fraction = side == source ? along : min(1, max(0, along))
            let center = bottom ? point.x + (0.5 - fraction) * size.width : point.y + (fraction - 0.5) * size.height
            let lift = max(0, display.depth(point, from: side) - hold - 8)
            return display.frame(side: side, size: size, center: center, lift: lift)
        }
    }
}
