import AppKit

/// Drives the real rail and card on a private defaults suite. No cursor
/// injection, live provider requests, screen capture or changes to Settings.
@MainActor
final class RailInteractionCheck {
    private let rail: RailController
    private let prefs = HotchPrefs.shared
    private let screen: NSScreen
    private let away = CGPoint(x: -100_000, y: -100_000)
    private var point = CGPoint.zero { didSet { rail.pointerMoved() } }
    private var buttons = 0
    private var reads = 0
    private var failures = 0

    static func run(benchmark: Bool) -> Never {
        NotchPanel.unseen = true
        Haptics.muted = true
        let suite = "com.hojaejung.hotch.rail-test." + UUID().uuidString
        HotchPrefs.defaultsOverride = UserDefaults(suiteName: suite)
        UsageHistoryStore.sharedOverride = UsageHistoryStore(persists: false)
        AppSettings.displayModeOverride = .remaining
        AppSettings.enabledProvidersOverride = ["claude", "codex"]
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        app.finishLaunching()
        guard let screen = NSScreen.screens.first else { print("No display"); exit(1) }
        let test = RailInteractionCheck(screen: screen)
        test.rail.start()
        test.wait(0.8)
        if benchmark { test.measure() } else { test.exercise() }
        test.rail.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        exit(test.failures == 0 ? 0 : 1)
    }

    private init(screen: NSScreen) {
        self.screen = screen
        let prefs = HotchPrefs.shared
        prefs.railDisplay = Displays.id(of: screen)
        prefs.edgeSide = .right
        prefs.railStyle = .detailed
        prefs.railFinish = .black
        prefs.railFocusClock = false
        prefs.railReadouts = [.claude, .codex, .memory, .cpu]
        prefs.edgeOffset = 0.1893
        prefs.bottomOffset = 0.825
        prefs.dialSize = 3
        prefs.dialMagnification = 4
        rail = RailController(card: CardPanelController(deps: CardMotionCheck.demoDeps()))
        point = away
        rail.pointer = PointerSource(location: { [unowned self] in reads += 1; return point },
                                     buttons: { [unowned self] in buttons }, watchClicks: { _ in nil })
    }

    private func wait(_ seconds: Double) {
        autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    }

    private func measure() {
        func usage() -> (Double, Double) {
            var r = rusage()
            getrusage(RUSAGE_SELF, &r)
            let cpu = Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) +
                Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) * 1e-6
            return (cpu, Double(r.ru_maxrss) / 1048576)
        }
        func record(_ name: String, _ work: () -> Void) {
            let start = CACurrentMediaTime(), before = usage()
            reads = 0
            work()
            let elapsed = CACurrentMediaTime() - start, after = usage()
            print(name, String(format: "%.2f s, %.3f%% CPU, %.1f MiB peak RSS, %d pointer reads",
                               elapsed, (after.0 - before.0) * 100 / elapsed, after.1, reads))
        }
        let tab = rail.restingFrame
        record("idle") { wait(5) }
        point = CGPoint(x: tab.midX, y: tab.midY)
        wait(0.7)
        record("parked") { wait(4) }
        record("sweep") {
            let start = CACurrentMediaTime()
            for i in 0..<300 {
                point.y = tab.midY + 0.43 * tab.height * sin(Double(i) * .pi / 36)
                wait(max(0, start + Double(i + 1) / 60 - CACurrentMediaTime()))
            }
        }
        rail.tapped()
        wait(0.7)
        record("open") { wait(3) }
        rail.tapped()
        point = away
        wait(0.7)
        record("settled") { wait(4) }
        for batch in 1...3 {
            record("open/close ×10, batch \(batch)") {
                for _ in 0..<10 {
                    rail.toggle()
                    wait(0.36)
                    rail.collapse()
                    wait(0.34)
                    check("unmounted after close", !rail.card.presence.mounted && !rail.card.isShown)
                }
            }
        }
    }

    /// Sample the rendered surface in display coordinates. Window frames
    /// alone include the transparent space reserved for magnification.
    private func drawn() -> CGRect {
        autoreleasepool {
            let panel = rail.panel
            guard let view = panel.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return .null }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let pixels = rep.bitmapData, rep.bitsPerPixel == 32 else { return .null }
            let w = rep.pixelsWide, h = rep.pixelsHigh, row = rep.bytesPerRow
            let first = rep.bitmapFormat.contains(.alphaFirst)
            let little = rep.bitmapFormat.contains(.thirtyTwoBitLittleEndian)
            let alpha = first == little ? 3 : 0
            var x0 = w, y0 = h, x1 = -1, y1 = -1
            for y in stride(from: 0, to: h, by: 2) {
                let line = pixels.advanced(by: y * row + alpha)
                for x in stride(from: 0, to: w, by: 2) where line[x * 4] > 112 {
                    x0 = min(x0, x); y0 = min(y0, y)
                    x1 = max(x1, x); y1 = max(y1, y)
                }
            }
            guard x1 >= x0, y1 >= y0 else { return .null }
            let sx = view.bounds.width / CGFloat(w), sy = view.bounds.height / CGFloat(h)
            return CGRect(x: panel.frame.minX + CGFloat(x0) * sx, y: panel.frame.maxY - CGFloat(y1 + 1) * sy,
                          width: CGFloat(x1 + 1 - x0) * sx, height: CGFloat(y1 + 1 - y0) * sy)
        }
    }

    private var checks = 0
    private var samples = 0

    private func check(_ name: String, _ passed: Bool, _ detail: @autoclosure () -> String = "") {
        checks += 1
        if !passed { failures += 1; print("FAIL", name, detail()) }
    }

    // Send events only to this test window. This exercises SwiftUI's
    // simultaneous button and drag recognisers without moving the Mac cursor.
    private func gesture(to end: CGPoint, side: HotchPrefs.EdgeSide) {
        let panel = rail.panel, tab = rail.restingFrame
        let start = CGPoint(x: tab.midX, y: tab.midY)
        point = start
        wait(0.52)
        var serial = 0
        func send(_ type: NSEvent.EventType, at position: CGPoint) {
            buttons = type == .leftMouseUp ? 0 : 1
            point = position
            serial += 1
            guard let event = NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
                                                 modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: panel.windowNumber, context: nil, eventNumber: serial,
                                                 clickCount: 1, pressure: buttons == 0 ? 0 : 1) else {
                check("construct local mouse event", false)
                return
            }
            panel.sendEvent(event)
            wait(0.025)
        }
        send(.leftMouseDown, at: start)
        var intact = true
        for i in 1...12 {
            let t = CGFloat(i) / 13
            send(.leftMouseDragged, at: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            intact = intact && rail.state.dragging && !drawn().isNull
        }
        send(.leftMouseUp, at: end)
        wait(0.52)
        let rest = rail.restingFrame
        let error = side == .bottom ? abs(rest.midX - end.x) : abs(rest.midY - end.y)
        check("SwiftUI drag to \(side)", intact && rail.state.side == side && !rail.state.dragging && error < 2,
              "end \(end), tab \(rest)")
        check("SwiftUI drag does not click", !rail.card.isShown && rail.state.phase == .collapsed)
        if rail.card.isShown { rail.collapse() }
        point = away
        wait(0.2)
    }

    private func exercise() {
        typealias Side = HotchPrefs.EdgeSide
        let full = screen.frame, visible = screen.visibleFrame
        print("Display", full, "visible", visible, "scale", screen.backingScaleFactor)
        let display = RailPlacement(full: full, visible: visible)

        func set(_ side: Side, size: Int, level: Int, offset: Double,
                 style: HotchPrefs.RailStyle = .detailed, finish: HotchPrefs.RailFinish = .black) {
            point = away
            prefs.railStyle = style
            prefs.railFinish = finish
            prefs.dialSize = size
            prefs.dialMagnification = level
            prefs.edgeOffset = offset
            prefs.bottomOffset = offset
            prefs.edgeSide = side
            rail.refreshPlacement()
            wait(0.45)
            check("size and edge changes agree before pickup", rail.restingFrame.size == rail.state.size &&
                    rail.state.side == side && rail.state.style == style && rail.state.dialSize == size)
        }

        func gap(_ box: CGRect, _ side: Side) -> CGFloat {
            switch side {
            case .right: full.maxX - box.maxX
            case .left: box.minX - full.minX
            case .bottom: box.minY - full.minY - 5
            }
        }

        func move(_ name: String, to side: Side, fraction: CGFloat, lift: CGFloat = 0,
                  raised: Bool = false, coalesced: Bool = false, pinned: Bool = false) {
            let initial = rail.restingFrame
            let source = rail.state.side
            let bottom = side == .bottom
            let press = CGPoint(x: initial.midX, y: initial.midY)
            point = press
            wait(0.46)
            if raised && !HMotion.reduceMotion {
                switch source {
                case .right: point.x = initial.minX - 7
                case .left: point.x = initial.maxX + 7
                case .bottom: point.y = initial.maxY + 7
                }
                wait(0.12)
                check(name + " raised face accepts pickup", rail.hitTest(point, tab: initial))
            }
            if pinned { rail.toggle(); wait(0.45) }
            let start = point
            let depth = source == side ? display.depth(start, from: source) :
                (bottom ? display.dockHeight : RailGeometry.width) * rail.state.scale / 2
            let end: CGPoint
            let center = bottom ? full.minX + fraction * full.width : visible.maxY - fraction * visible.height
            let normal = depth + lift
            switch side {
            case .left: end = CGPoint(x: full.minX + normal, y: center)
            case .right: end = CGPoint(x: full.maxX - normal, y: center)
            case .bottom: end = CGPoint(x: center, y: full.minY + 5 + normal)
            }
            var blanks = 0, drift: CGFloat = 0, seam: CGFloat = 0, reverse: CGFloat = 0
            var lastGap = CGFloat.infinity
            func sample(center expected: CGFloat?, landing: Bool) {
                wait(0.012)
                let box = drawn()
                samples += 1
                guard !box.isNull else { blanks += 1; return }
                guard let expected else { return }
                let offset = (bottom ? box.midX : box.midY) - expected
                drift = max(drift, abs(offset))
                let distance = gap(box, side)
                if lift == 0 { seam = max(seam, abs(distance)) }
                if landing {
                    reverse = max(reverse, distance - lastGap, -distance)
                    lastGap = min(lastGap, distance)
                }
            }
            buttons = 1
            let steps = 14
            for i in 0...(coalesced ? steps - 3 : steps) {
                let t = CGFloat(i) / CGFloat(steps)
                point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                rail.drag(.changed(.zero))
                var expected: CGFloat?
                if source == side {
                    let half = (bottom ? initial.width : initial.height) / 2
                    expected = bottom ? min(full.maxX - 5 - half, max(full.minX + 5 + half, point.x))
                        : min(visible.maxY - 6 - half, max(visible.minY + 6 + half, point.y))
                }
                sample(center: expected, landing: false)
            }
            point = end
            buttons = 0
            rail.drag(.ended)
            rail.tapped() // The same mouse-up must not toggle the card.
            let final = rail.restingFrame
            let half = (bottom ? final.width : final.height) / 2
            let expected = bottom ? min(full.maxX - 5 - half, max(full.minX + 5 + half, center))
                : min(visible.maxY - 6 - half, max(visible.minY + 6 + half, center))
            let until = CACurrentMediaTime() + 0.62
            repeat { sample(center: expected, landing: true) } while CACurrentMediaTime() < until
            check(name + " visible throughout", blanks == 0, "\(blanks) missing frames")
            check(name + " follows pointer through release", drift < 3, "max drift \(drift)")
            check(name + " no detach or rebound", seam < 2.5 && reverse < 2.5, "gap \(seam), reversal \(reverse)")
            check(name + " rests on edge", abs(gap(drawn(), side)) < 2.5 && prefs.edgeSide == side && !rail.state.dragging)
            check(name + " preserves click state", rail.card.isShown == pinned && rail.card.pinned == pinned)
            check(name + " no immediate remagnification", rail.state.lens.amount == 0)
            let saved = HotchPrefs(defaults: HotchPrefs.defaultsOverride!)
            check(name + " position survives reload", saved.edgeSide == side && saved.railDisplay == Displays.id(of: screen)
                  && abs((bottom ? saved.bottomOffset : saved.edgeOffset) - display.offset(of: final, side: side)) < 0.0001)
            if pinned { rail.collapse() }
            point = away
            wait(0.1)
            rail.refreshPlacement()
            wait(0.12)
            check(name + " no second snap on refresh", final == rail.restingFrame)
        }

        gesture(to: CGPoint(x: full.maxX - 22, y: visible.midY), side: .right)
        gesture(to: CGPoint(x: full.minX + 25, y: visible.midY), side: .left)
        gesture(to: CGPoint(x: full.midX, y: full.minY + 20), side: .bottom)
        gesture(to: CGPoint(x: full.maxX - 18, y: visible.midY), side: .right)
        set(.right, size: 3, level: 4, offset: 0.1893)
        move("right, normal", to: .right, fraction: 0.66)
        move("rapid release near top", to: .right, fraction: 0.02, coalesced: true)
        move("pickup outside tab", to: .right, fraction: 0.48, raised: true)
        move("across display", to: .left, fraction: 0.36)
        move("left, release away", to: .left, fraction: 0.75, lift: 120)
        move("left, upper corner", to: .left, fraction: 0.025)
        move("turn towards Dock", to: .bottom, fraction: 0.15)
        move("bottom right corner", to: .bottom, fraction: 0.99)
        move("bottom left corner", to: .bottom, fraction: 0.01, coalesced: true)
        move("drop above Dock", to: .bottom, fraction: 0.64, lift: 100)
        move("turn away from Dock", to: .right, fraction: 0.45)
        move("right, release away", to: .right, fraction: 0.25, lift: 120)
        for side in Side.allCases {
            set(side, size: 8, level: 8, offset: 0.02)
            move("\(side) largest", to: side, fraction: 0.98)
            set(side, size: 0, level: 0, offset: 0.85, finish: .white)
            move("\(side) smallest, lens off", to: side, fraction: 0.12)
        }
        set(.left, size: 2, level: 6, offset: 0.8, style: .minimal)
        move("minimal", to: .left, fraction: 0.22)
        set(.right, size: 3, level: 4, offset: 0.37)
        move("pinned card", to: .right, fraction: 0.71, pinned: true)
        wait(0.35)
        check("closed card releases content", !rail.card.presence.mounted)
        print("Rail interactions — \(checks) checks, \(samples) frames, \(failures) failures")
    }
}
