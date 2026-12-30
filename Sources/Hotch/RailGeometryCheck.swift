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
        for full in displays {
            let visible = full.insetBy(dx: 0, dy: 50)
            let display = RailPlacement(full: full, visible: visible)
            check("Dock height follows the destination screen", display.dockHeight == 44)
            for side in HotchPrefs.EdgeSide.allCases {
                var stable = true
                for size in RailLens.sizes {
                    let scale = RailLens.scale(size: size)
                    let shape = side == .bottom ? CGSize(width: 244 * scale, height: 44 * scale)
                        : CGSize(width: 40 * scale, height: 272 * scale)
                    for offset in [0.0, 0.2, 0.5, 0.92, 1.0] {
                        let tab = display.attached(side: side, size: shape, offset: offset)
                        let press = CGPoint(x: tab.midX, y: tab.midY)
                        let grab = RailPlacement.Grab(press: press, tab: tab, side: side, display: display)
                        let held = grab.frame(at: press, side: side, size: shape, display: display)
                        let saved = display.offset(of: held, side: side)
                        let restored = display.attached(side: side, size: shape, offset: saved)
                        stable = stable && full.insetBy(dx: -0.01, dy: -0.01).contains(held)
                            && hypot(held.minX - tab.minX, held.minY - tab.minY) < 0.001
                            && hypot(restored.minX - tab.minX, restored.minY - tab.minY) < 0.001
                    }
                }
                check("\(side) pickup and restore across sizes on \(full.origin)", stable)
            }
            let diagonal = CGPoint(x: full.minX + 60, y: full.minY + 62)
            check("stable near the diagonal, turns deliberately",
                  display.nearest(to: diagonal, keeping: .bottom) == .bottom &&
                  display.nearest(to: diagonal, keeping: .left) == .left &&
                  display.nearest(to: CGPoint(x: diagonal.x + 40, y: diagonal.y), keeping: .left) == .bottom)
        }
        let second = RailPlacement(full: displays[1], visible: displays[1].insetBy(dx: 0, dy: 90))
        check("a taller Dock affects only its own display", second.dockHeight == 83)

        let heights: [CGFloat] = [196, 324, CardMetrics.maxHeight]
        check("every readout has at least a 40pt slot", RailGeometry.slot >= 40)
        check("side target is at least 40pt wide", RailGeometry.width >= 40)

        let claude = RailSlotPolicy.Target.provider("claude")
        let codex = RailSlotPolicy.Target.provider("codex")
        let gemini = RailSlotPolicy.Target.provider("gemini")
        let chosen: [RailSlotPolicy.Target] = [claude, codex, .sessions, .memory]
        var policy = RailSlotPolicy()
        check("before any choice the tab shows Claude, Sessions and Memory",
              policy.targets == [claude, .sessions, .memory])
        policy.update(chosen: chosen, focusClock: true, focusActive: false, expanded: false)
        check("readouts follow Settings' choice and order", policy.targets == chosen)
        policy.update(chosen: [claude, codex, gemini, .sessions, .memory], focusClock: true, focusActive: false, expanded: false)
        check("Gemini sits beside Claude and Codex",
              policy.targets == [claude, codex, gemini, .sessions, .memory])
        policy.update(chosen: [], focusClock: true, focusActive: false, expanded: false)
        check("choosing nothing still leaves Sessions", policy.targets == [.sessions])
        let all: [RailSlotPolicy.Target] = [claude, codex, gemini, .sessions, .memory, .cpu]
        policy.update(chosen: all, focusClock: true, focusActive: false, expanded: false)
        check("all six choices fit, including CPU when a third provider is enabled", policy.targets == all)
        policy.update(chosen: all + [.provider("grok")], focusClock: true, focusActive: false, expanded: false)
        check("the tab caps excess readouts", policy.targets == all)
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
            check("a moving label preserves the percentage and returns to the original sweep", (0...100).allSatisfy { step in
                let tuck = CGFloat(step) / 100
                let dial = RailDial(share: 0.37, bottom: dock, tuck: tuck)
                return abs((dial.end - dial.start) / dial.sweep - 0.37) < 0.0001 &&
                    dial.sweep > 230 && (step != 100 || dial.sweep == zero.sweep)
            })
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
            let frame = CGRect(x: -400, y: -256, width: dock ? 200 : 40, height: dock ? 44 : 228)
            func position(_ point: CGPoint) -> CGFloat? {
                let along = dock ? point.x - frame.minX : frame.maxY - point.y
                return RailWave.cursor(at: along, side: dock ? .bottom : .right, count: 4, amount: 0,
                                       base: frame.size, canvas: frame.size, anchor: 0)
            }
            check("\(label): slot centres are stable on a secondary display", (0..<4).allSatisfy { i in
                let c = RailGeometry.center(i, bottom: dock)
                return position(dock ? CGPoint(x: frame.minX + c, y: frame.midY)
                                     : CGPoint(x: frame.midX, y: frame.maxY - c)) == CGFloat(i)
            })
            check("\(label): extended end caps still belong to the nearest dial",
                  position(frame.origin) == (dock ? 0 : 3) &&
                  position(CGPoint(x: frame.maxX, y: frame.maxY)) == (dock ? 3 : 0))
            let levels = RailLens.levels.map { 1 + RailLens.growth(level: $0) }
            check("\(label): Off to 3x, with 2.5x as the standard lift",
                  levels.first == 1 && levels.last == 3 && levels[RailLens.standardLevel] == 2.5 &&
                  zip(levels, levels.dropFirst()).allSatisfy { $0 < $1 })
            check("\(label): resting and hover sizes are independent", RailLens.sizes.allSatisfy { step in
                let scale = RailLens.scale(size: step)
                let large = CGRect(origin: frame.origin, size: CGSize(width: frame.width * scale, height: frame.height * scale))
                let center = RailGeometry.center(2, bottom: dock) * scale
                let p = dock ? CGPoint(x: large.minX + center, y: large.midY)
                             : CGPoint(x: large.midX, y: large.maxY - center)
                let along = (dock ? p.x - large.minX : large.maxY - p.y) / scale
                let slot = RailWave.cursor(at: along, side: dock ? .bottom : .right, count: 4, amount: 0,
                                           base: frame.size, canvas: frame.size, anchor: 0)
                return abs(slot - 2) < 0.001
            })
            func wave(_ cursor: CGFloat) -> RailWave {
                RailWave(lens: RailLens(position: cursor, amount: RailWave.maxGrowth), count: 4, bottom: dock)
            }
            let leading = wave(0).cells
            check("\(label): centred dial leads with a gentle falloff",
                  zip(leading, [3.0, 2.5, 1.5, 1]).allSatisfy { abs($0.scale - $1) < 0.001 })
            check("\(label): magnification crosses the boundary continuously",
                  wave(0.5).cells[0].scale == wave(0.5).cells[1].scale &&
                  abs(wave(0.499).cells[0].scale - wave(0.501).cells[0].scale) < 0.004)
            check("\(label): the wave fits and readings stay apart at maximum growth", (0...300).allSatisfy { step in
                let layout = wave(CGFloat(step) / 100)
                return layout.extensionLength <= 175 &&
                    zip(layout.cells, layout.cells.dropFirst()).allSatisfy { a, b in
                        b.center - a.center > a.radius + b.radius + 6
                    }
            })
        }
        func sweep(hz: Int) -> RailLens {
            var lens = RailLens()
            for _ in 0..<(hz / 10) { lens = lens.following(3, level: 6, elapsed: 1 / Double(hz)) }
            return lens
        }
        let fast = sweep(hz: 120), normal = sweep(hz: 60)
        check("different refresh rates agree on entry", abs(fast.amount - normal.amount) < 0.001 &&
              fast.position == 3 && fast.amount > 1.25 && fast.amount < 1.5)
        let reversing = fast.following(0, level: 6, elapsed: 1 / 120)
        check("rapid reversal moves continuously", reversing.position < 3 && reversing.position > 2)
        var leaving = reversing
        for _ in 0..<40 { leaving = leaving.following(nil, level: 6, elapsed: 1 / 60) }
        check("exiting stops the animation at rest", leaving == RailLens())
        for hz in [60, 120] {
            var exiting = RailLens(position: 2, amount: RailWave.maxGrowth)
            for _ in 0..<(hz * 35 / 100) {
                exiting = exiting.following(nil, level: RailLens.levels.upperBound, elapsed: 1 / Double(hz))
            }
            check("3x releases fully within 350 ms at \(hz) Hz", exiting == RailLens())
        }
        let saved = RailGeometry.count
        defer { RailGeometry.count = saved }
        for count in 1...RailGeometry.maxCount {
            RailGeometry.count = count
            let bounds = CGRect(x: 0, y: 0, width: RailGeometry.width, height: RailGeometry.height)
            let right = RailSurface(side: .right, base: bounds.size).path(in: bounds)
            let left = RailSurface(side: .left, base: bounds.size).path(in: bounds)
            // Compare every Bézier control point. Sampling a vertical line
            // with Path.contains depends on OS-specific edge rounding.
            let label = "\(count) readouts"
            var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: bounds.width, ty: 0)
            let reflected = right.cgPath.copy(using: &mirror)
            check("\(label): shoulders are mirror images", reflected == left.cgPath)
            // The one-point overhang closes the glass outside the screen.
            check("\(label): right edge stays fixed", right.cgPath.boundingBox ==
                  CGRect(x: 0, y: 0, width: bounds.width + 1, height: bounds.height))
            check("\(label): left edge stays fixed", left.cgPath.boundingBox ==
                  CGRect(x: -1, y: 0, width: bounds.width + 1, height: bounds.height))
            for side in HotchPrefs.EdgeSide.allCases {
                let dock = side == .bottom
                let base = dock ? CGSize(width: RailGeometry.bottomWidth, height: 44) : bounds.size
                let canvas = RailWave.canvas(base: base, bottom: dock)
                let thickness = dock ? base.height : base.width
                let baseline = (thickness - RailWave.diameter(bottom: dock)) / 2
                let span = (dock ? canvas.width - base.width : canvas.height - base.height) / 2
                check("\(side), \(count): fixed baseline, exact diameter, safe ends and stable cursor", RailLens.levels.allSatisfy { level in
                    let amount = RailLens.growth(level: level)
                    for anchor in [-span, 0, span] {
                        for step in 0...((count - 1) * 8) {
                            let x = CGFloat(step) / 8
                            let row = RailWave(lens: RailLens(position: x, amount: amount), count: count, bottom: dock)
                            var centers: [CGFloat] = []
                            for cell in row.cells {
                                let p = row.position(cell, side: side, base: base, canvas: canvas, anchor: anchor)
                                let depth = dock ? canvas.height - p.y : side == .right ? canvas.width - p.x : p.x
                                let radius = cell.radius
                                let face = CGRect(origin: p, size: .zero).insetBy(dx: -radius, dy: -radius)
                                let art = cell.diameter + (RailWave.faceRadius * 2 - cell.diameter) * cell.tuck
                                guard abs(depth - radius - baseline) < 0.001,
                                      abs(art * cell.artworkScale - 2 * radius) < 0.001,
                                      CGRect(origin: .zero, size: canvas).contains(face),
                                      row.contains(p, side: side, base: base, canvas: canvas, anchor: anchor) else { return false }
                                centers.append(dock ? p.x : p.y)
                            }
                            let i = Int(x), j = min(i + 1, count - 1)
                            let along = centers[i] + (centers[j] - centers[i]) * (x - CGFloat(i))
                            let cursor = RailWave.cursor(at: along, side: side, count: count, amount: amount,
                                                         base: base, canvas: canvas, anchor: anchor)
                            guard abs(cursor - x) < 0.002 else { return false }
                        }
                    }
                    return true
                })
            }
            if count == 4 {
                let base = bounds.size
                let canvas = RailWave.canvas(base: base, bottom: false)
                let wave = RailWave(lens: RailLens(position: 1.5, amount: RailWave.maxGrowth), count: 4, bottom: false)
                let gap = CGPoint(x: canvas.width - base.width - 12, y: canvas.height / 2)
                check("crossing between raised dials sustains hover and passes clicks through",
                      wave.contains(gap, side: .right, base: base, canvas: canvas, tracking: true) &&
                      !wave.contains(gap, side: .right, base: base, canvas: canvas))
                let short = CGSize(width: canvas.width, height: base.height + 90)
                let limit = RailWave.limit(bottom: false, base: base, canvas: short)
                check("a short display limits spread before it clips an end", (0...60).allSatisfy { step in
                    let lens = RailLens(position: CGFloat(step) / 20, amount: limit)
                    return base.height + RailWave(lens: lens, count: 4, bottom: false).extensionLength <= short.height
                })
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
        check("four side readings fit a 40 × 228pt tab", RailGeometry.width == 40 && RailGeometry.height == 228)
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
