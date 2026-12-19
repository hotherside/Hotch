import Foundation
import CoreGraphics
import SwiftUI

/// `--check-rail`: verifies the boundary cases behind jumping targets and
/// cards, without opening windows or changing the user's saved rail position.
enum RailGeometryCheck {
    static func runBlockingAndExit() -> Never {
        var failures = 0
        func check(_ name: String, _ passed: Bool) {
            if passed { print("  ok    \(name)") }
            else { print("  FAIL  \(name)"); failures += 1 }
        }
        let displays = [
            CGRect(x: 0, y: 38, width: 1440, height: 838),
            CGRect(x: -1920, y: 25, width: 1920, height: 1030),
            CGRect(x: 1440, y: -640, width: 1024, height: 730),
        ]
        let heights: [CGFloat] = [196, 324, CardMetrics.maxHeight]
        check("every readout has at least a 40pt slot", RailGeometry.slot >= 40)
        check("side target is at least 40pt wide", RailGeometry.width >= 40)

        let claude = RailSlotPolicy.Target.provider("claude")
        let codex = RailSlotPolicy.Target.provider("codex")
        let chosen: [RailSlotPolicy.Target] = [claude, codex, .sessions, .memory]
        var policy = RailSlotPolicy()
        check("before any choice the tab shows Claude, Sessions and Memory",
              policy.targets == [claude, .sessions, .memory])
        policy.update(chosen: chosen, focusClock: true, focusActive: false, expanded: false)
        check("readouts follow Settings' choice and order", policy.targets == chosen)
        policy.update(chosen: [], focusClock: true, focusActive: false, expanded: false)
        check("choosing nothing still leaves Sessions", policy.targets == [.sessions])
        policy.update(chosen: chosen + [.cpu, .provider("grok")], focusClock: true, focusActive: false, expanded: false)
        check("the tab never grows past five readouts", policy.targets.count == RailGeometry.maxCount)
        policy.update(chosen: chosen, focusClock: true, focusActive: false, expanded: false)
        policy.update(chosen: chosen, focusClock: true, focusActive: false, expanded: true)
        policy.update(chosen: chosen, focusClock: true, focusActive: true, expanded: true)
        check("Focus starting cannot move an open readout", policy.targets == chosen)
        policy.update(chosen: chosen, focusClock: true, focusActive: true, expanded: false)
        check("closing brings running Focus into the last slot",
              policy.targets == [claude, codex, .sessions, .focus])
        policy.update(chosen: chosen, focusClock: true, focusActive: true, expanded: true)
        policy.update(chosen: chosen, focusClock: true, focusActive: false, expanded: true)
        check("a finishing timer cannot move an open Focus readout",
              policy.targets == [claude, codex, .sessions, .focus])
        policy.update(chosen: chosen, focusClock: true, focusActive: false, expanded: false)
        check("closing restores the last readout after Focus finishes", policy.targets == chosen)
        policy.update(chosen: chosen, focusClock: false, focusActive: true, expanded: false)
        check("with the Focus clock off a timer leaves the readouts alone", policy.targets == chosen)
        policy.update(chosen: chosen, focusClock: true, focusActive: false, expanded: true)
        policy.update(chosen: [claude, .sessions], focusClock: true, focusActive: false, expanded: true)
        check("a new choice waits until the card closes", policy.targets == chosen)
        policy.update(chosen: [claude, .sessions], focusClock: true, focusActive: false, expanded: false)
        check("closing applies the new choice", policy.targets == [claude, .sessions])

        for dock in [false, true] {
            let zero = RailDial(share: 0, bottom: dock)
            let full = RailDial(share: 1, bottom: dock)
            check("open dial: zero and full are distinct", zero.end == 130 && full.end == 410 &&
                  zero.marker != nil && full.marker != nil && zero.marker != full.marker)
            check("open dial: unknown readings have no marker", [nil, .nan, .infinity].allSatisfy {
                RailDial(share: $0, bottom: dock).marker == nil
            })
            check("open dial: bounded whole percents", RailDial(share: -1, bottom: dock).fraction == 0 &&
                  RailDial(share: 1.4, bottom: dock).fraction == 1 &&
                  RailDial(share: 0.374, bottom: dock).fraction == 0.37)
            check("open dial: enlarged marker stays clear of the icon and inside its slot", (0...100).allSatisfy {
                guard let p = RailDial(share: Double($0) / 100, bottom: dock).marker else { return false }
                return abs(p.x) + 3.5 < RailGeometry.width / 2 && p.y - 3.5 > (dock ? -15.5 : -19)
                    && hypot(p.x, p.y) - 3.5 > 8
            })
        }
        for dock in [false, true] {
            let label = dock ? "Dock" : "side"
            let frame = CGRect(x: -400, y: -256, width: dock ? 200 : 40, height: dock ? 44 : 216)
            func position(_ point: CGPoint) -> CGFloat? {
                RailGeometry.dialPosition(at: point, in: frame, bottom: dock, count: 4)
            }
            check("\(label): slot centres are stable on a secondary display", (0..<4).allSatisfy { i in
                let c = RailGeometry.center(i, bottom: dock)
                return position(dock ? CGPoint(x: frame.minX + c, y: frame.midY)
                                     : CGPoint(x: frame.midX, y: frame.maxY - c)) == CGFloat(i)
            })
            check("\(label): empty padding and adjacent windows don't magnify",
                  position(frame.origin) == nil && position(CGPoint(x: frame.maxX + 1, y: frame.midY)) == nil)
            func lens(_ i: Int, _ position: CGFloat?, level: Int = RailDialHover.levels.upperBound) -> RailDialHover {
                RailDialHover(index: i, position: position, bottom: dock, level: level)
            }
            let levels = RailDialHover.levels.map { lens(0, 0, level: $0).scale }
            check("\(label): Off leaves every dial in place", lens(1, 0, level: 0) == lens(1, nil) && levels.first == 1)
            check("\(label): slider grows steadily and retains the previous scale",
                  zip(levels, levels.dropFirst()).allSatisfy { $0 < $1 } &&
                  levels[RailDialHover.standardLevel] == (dock ? 1.09 : 1.16))
            check("\(label): largest setting fits the fixed tab", levels.last == (dock ? 1.11 : 1.20))
            check("\(label): exits return to identity", lens(0, nil).scale == 1 && lens(0, nil).offset == .zero)
            check("\(label): centred dial leads with a gentle falloff",
                  lens(0, 0).scale > lens(1, 0).scale && lens(1, 0).scale > 1 && lens(2, 0).scale == 1)
            check("\(label): magnification crosses the boundary continuously",
                  lens(0, 0.5).scale == lens(1, 0.5).scale &&
                  abs(lens(0, 0.499).scale - lens(0, 0.501).scale) < 0.001)
            check("\(label): adjacent dials and labels have room throughout a sweep", (0...300).allSatisfy { step in
                let cursor = CGFloat(step) / 100
                return (0..<3).allSatisfy { index in
                    let a = lens(index, cursor), b = lens(index + 1, cursor)
                    let gap = dock ? b.offset.width - a.offset.width : b.offset.height - a.offset.height
                    let extent: CGFloat = dock ? 17 : 21
                    return RailGeometry.slot + gap > extent * (a.scale + b.scale)
                }
            })
        }
        let saved = RailGeometry.count
        defer { RailGeometry.count = saved }
        for count in 1...RailGeometry.maxCount {
            RailGeometry.count = count
            let bounds = CGRect(x: 0, y: 0, width: RailGeometry.width, height: RailGeometry.height)
            for lift: CGFloat in [0, 0.5, 1, 1.1] {
                let right = EdgeTabShape(right: true, taper: RailGeometry.taper, lift: lift).path(in: bounds)
                let left = EdgeTabShape(right: false, taper: RailGeometry.taper, lift: lift).path(in: bounds)
                // Compare every Bézier control point. Sampling a vertical line
                // with Path.contains depends on OS-specific edge rounding.
                let label = "\(count) readouts at lift \(lift)"
                var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: bounds.width, ty: 0)
                let reflected = right.cgPath.copy(using: &mirror)
                check("\(label): shoulders are mirror images", reflected == left.cgPath)
                // The one-point overhang closes the glass outside the screen.
                check("\(label): right edge stays fixed", right.cgPath.boundingBox ==
                      CGRect(x: 0, y: 0, width: bounds.width + 1, height: bounds.height))
                check("\(label): left edge stays fixed", left.cgPath.boundingBox ==
                      CGRect(x: -1, y: 0, width: bounds.width + 1, height: bounds.height))
            }
            check("\(count) readouts: alerts follow centred Dock readings",
                  RailGeometry.center(0, bottom: true) + RailGeometry.center(count - 1, bottom: true)
                    == RailGeometry.bottomWidth)
            check("\(count) readouts: the side footprint keeps equal room around them",
                  RailGeometry.height == RailGeometry.endInset * 2 + CGFloat(count) * RailGeometry.slot)
            for bottom in [false, true] {
                let extent = bottom ? RailGeometry.bottomWidth : RailGeometry.height
                for index in 0..<count {
                    let center = RailGeometry.center(index, bottom: bottom)
                    check("\(count) readouts: \(bottom ? "bottom" : "side") slot \(index) fits inside",
                          center - RailGeometry.slot / 2 >= 0 && center + RailGeometry.slot / 2 <= extent)
                }
            }
        }
        RailGeometry.count = chosen.count
        check("four side readings fit a 40 × 216pt tab", RailGeometry.width == 40 && RailGeometry.height == 216)
        check("the Dock bar retains its original width", RailGeometry.bottomWidth == 200)
        for (displayIndex, visible) in displays.enumerated() {
            for side in RailGeometry.Side.allCases {
                for fraction: CGFloat in [0, 0.5, 1] {
                    let y = visible.minY + 6 + (visible.height - RailGeometry.height - 12) * fraction
                    let rail: CGRect
                    switch side {
                    case .left: rail = CGRect(x: visible.minX, y: y, width: RailGeometry.width, height: RailGeometry.height)
                    case .right: rail = CGRect(x: visible.maxX - RailGeometry.width, y: y, width: RailGeometry.width, height: RailGeometry.height)
                    case .bottom: rail = CGRect(x: visible.minX + 6 + (visible.width - RailGeometry.bottomWidth - 12) * fraction,
                                               y: visible.minY - 34,
                                               width: RailGeometry.bottomWidth, height: 44)
                    }
                    let attachment = RailGeometry.cardAttachment(rail: rail, visible: visible, side: side, maximumHeight: CardMetrics.maxHeight)
                    let frames = heights.map { RailGeometry.cardFrame(size: CGSize(width: CardMetrics.width, height: $0), rail: rail,
                                                                      visible: visible, side: side, attachment: attachment) }
                    let label = "display \(displayIndex), \(side), position \(fraction)"
                    check("cards remain inside the display: \(label)", frames.allSatisfy { visible.contains($0) })
                    check("changing page keeps its attachment: \(label)", frames.allSatisfy {
                        abs((side == .bottom ? $0.minY : $0.maxY) - attachment) < 0.01
                    })
                    check("diagonal trips from all rail targets retain hover: \(label)", frames.allSatisfy { card in
                        (0..<RailGeometry.count).allSatisfy { slot in
                            let start = side == .bottom
                                ? CGPoint(x: rail.minX + RailGeometry.center(slot, bottom: true), y: rail.midY)
                                : CGPoint(x: rail.midX, y: rail.maxY - RailGeometry.center(slot))
                            let destination = CGPoint(x: card.midX, y: card.midY)
                            return (0...10).allSatisfy { step in
                                let share = CGFloat(step) / 10
                                let point = CGPoint(x: start.x + (destination.x - start.x) * share,
                                                    y: start.y + (destination.y - start.y) * share)
                                return RailGeometry.hoverBridgeContains(point, rail: rail, card: card)
                            }
                        }
                    })
                    check("the rail/card gap retains hover: \(label)", frames.allSatisfy { card in
                        let crossing: CGPoint
                        switch side {
                        case .left: crossing = CGPoint(x: (rail.maxX + card.minX) / 2, y: rail.midY)
                        case .right: crossing = CGPoint(x: (card.maxX + rail.minX) / 2, y: rail.midY)
                        case .bottom: crossing = CGPoint(x: rail.midX, y: (rail.maxY + card.minY) / 2)
                        }
                        return RailGeometry.hoverBridgeContains(crossing, rail: rail, card: card)
                    })
                }
            }
        }
        print(failures == 0 ? "Rail geometry checks passed." : "\(failures) rail geometry checks failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
