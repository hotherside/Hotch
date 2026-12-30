import AppKit
import Carbon.HIToolbox
import Combine
import QuartzCore
import SwiftUI

// MARK: - What every anchor needs

/// The stores and actions the card and its anchors draw from, passed as one
/// value so adding an anchor does not mean threading eight parameters.
@MainActor
struct CardDeps {
    let store: UsageStore
    let sessionStore: SessionStore
    let clipboard: ClipboardStore
    let focus: FocusStore
    let system: SystemMonitor
    let backpack: BackpackManager
    let pages: PopoverPageModel
    var openSettings: () -> Void = {}
    var signInClaude: () -> Void = {}
    var refresh: () -> Void = {}
    var quit: () -> Void = {}
    /// Brings forward the app a session runs in, and puts the card away.
    var jump: (AgentSession) -> Void = { _ in }
    /// A click on an alert: go to the session, or open what it is about.
    var actOnAlert: (LiveActivity) -> Void = { _ in }
}

/// The anchors share one motion family with the card.
enum AnchorMotion {
    static var morph: Animation { HMotion.reduceMotion ? .linear(duration: 0.01) : .spring(duration: 0.32, bounce: 0.12) }
    static var settle: TimeInterval { HMotion.reduceMotion ? 0.01 : 0.34 }
    static let dwell: TimeInterval = 0.22
    static let leave: TimeInterval = 0.3
    static var glide: TimeInterval { HMotion.reduceMotion ? 0.01 : 0.28 }
    static let poll: TimeInterval = 0.025
}

/// Where the pointer is, which buttons are down, and clicks in other apps.
/// The edge tab reads all three through this, so `--check-card-motion` can
/// script hovers and clicks without moving the real pointer or watching the
/// person's real clicks.
@MainActor
struct PointerSource {
    var location: () -> CGPoint = { NSEvent.mouseLocation }
    var buttons: () -> Int = { NSEvent.pressedMouseButtons }
    /// Calls back on each click outside Hotch; the token removes the watch.
    var watchClicks: (@escaping () -> Void) -> Any? = { handler in
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in handler() }
    }
}

// MARK: - The card window

@MainActor
final class CardPresence: ObservableObject {
    /// Opening or closing restarts the quiet minute a downloaded update waits.
    @Published var visible = false {
        didSet { if visible != oldValue { AppUpdater.shared.noteActivity() } }
    }
    /// Where the card grows from: the side of the anchor that opened it.
    @Published var origin: UnitPoint = .topTrailing
    @Published var fromRail = false
    @Published var finish: HotchPrefs.RailFinish = .liquidGlass
    @Published var showsTabs = true
    /// The menu bar's card also carries refresh and quit.
    @Published var showsAppButtons = false
    /// The window corner that stays put while the card changes height. The
    /// card is drawn against it, so the window catching up a frame later
    /// (or shrinking only after the motion) never moves the card.
    @Published var alignment: Alignment = .topTrailing
    /// The card's content exists only while it is on screen (and for the
    /// fade out). A hidden card that kept observing the stores re-rendered
    /// on every system tick, which cost a sustained 40% of a core.
    @Published var mounted = false
}

private struct CardSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

struct CardRoot: View {
    @ObservedObject var presence: CardPresence
    let deps: CardDeps
    let onSize: (CGSize) -> Void
    @ObservedObject private var settings = AppSettings.shared

    // Let the glass lead by a few points along the opening axis. Content
    // fades at its final size and position, including on a low or offset rail.
    private var glass: some View {
        let dock = presence.origin == .bottom
        let tucked = presence.fromRail && !presence.visible && !HMotion.reduceMotion
        return GlassBackground(radius: CardMetrics.radius, finish: presence.finish)
            .scaleEffect(x: tucked && !dock ? 0.955 : 1,
                         y: tucked && dock ? 0.968 : 1,
                         anchor: presence.origin)
            .animation(HMotion.reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.24, 1, duration: 0.18),
                       value: presence.visible)
    }

    var body: some View {
        Group {
            if presence.mounted {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    CompactCard(store: deps.store, sessionStore: deps.sessionStore, clipboard: deps.clipboard,
                                focus: deps.focus, pages: deps.pages, system: deps.system, backpack: deps.backpack,
                                now: context.date, showsTabs: presence.showsTabs,
                                showsAppButtons: presence.showsAppButtons,
                                onRefresh: deps.refresh, onOpenSettings: deps.openSettings,
                                onQuit: deps.quit,
                                onSignInClaude: deps.signInClaude, onJump: deps.jump)
                }
            } else {
                Color.clear.frame(width: CardMetrics.width, height: 10)
            }
        }
        .environment(\.usageDisplayMode, settings.displayMode)
        .background(glass)
        .clipShape(RoundedRectangle(cornerRadius: CardMetrics.radius, style: .continuous))
        .fixedSize()
        .background(GeometryReader { geo in
            Color.clear.preference(key: CardSizeKey.self, value: geo.size)
        })
        .onPreferenceChange(CardSizeKey.self) { onSize($0) }
        .opacity(presence.visible ? 1 : 0)
        .animation(HMotion.reduceMotion ? nil : .easeOut(duration: 0.16), value: presence.visible)
        .modifier(PinnedToCorner(alignment: presence.alignment))
    }
}

/// Holds the card against the window corner it grows from, whatever the
/// window's size. A flexible frame grew past a window that had not yet
/// caught up with a taller page, and the hosting view centred the overflow
/// for that one pass. The page's height animation then started from the
/// centred spot, so the card's anchored edge dropped and slid back on every
/// switch to a taller page. This always takes exactly the window's size and
/// lets the card overflow on the side away from its corner, while still
/// reporting the card's own size as the window's ideal one.
struct PinnedToCorner: ViewModifier {
    var alignment: Alignment
    func body(content: Content) -> some View {
        PinnedLayout(alignment: alignment) { content }
    }
}

private struct PinnedLayout: Layout {
    var alignment: Alignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: proposal.width ?? ideal.width, height: proposal.height ?? ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let size = card.sizeThatFits(.unspecified)
        let across: CGFloat = alignment.horizontal == .leading ? 0 : alignment.horizontal == .trailing ? 1 : 0.5
        let down: CGFloat = alignment.vertical == .top ? 0 : alignment.vertical == .bottom ? 1 : 0.5
        card.place(at: CGPoint(x: bounds.minX + (bounds.width - size.width) * across,
                               y: bounds.minY + (bounds.height - size.height) * down),
                   proposal: ProposedViewSize(size))
    }
}

extension HotchPrefs.RailFinish {
    /// Apply the palette to the anchor's own windows only. Clearing the
    /// override hands Liquid Glass back to the system, including automatic mode.
    var appearance: NSAppearance? {
        switch self {
        case .white: return NSAppearance(named: .aqua)
        case .black: return NSAppearance(named: .darkAqua)
        case .liquidGlass: return nil
        }
    }

    var solid: Color? {
        switch self {
        case .white: return .white
        case .black: return .black
        case .liquidGlass: return nil
        }
    }
}

struct GlassBackground: View {
    var radius: CGFloat
    var finish: HotchPrefs.RailFinish = .liquidGlass
    var corners: RectangleCornerRadii? = nil
    var outline: AnyShape? = nil
    var body: some View {
        GlassShape(shape: outline
            ?? corners.map { AnyShape(UnevenRoundedRectangle(cornerRadii: $0, style: .continuous)) }
            ?? AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)), finish: finish)
    }
}

/// A shared surface for the rail, cards and alerts.
struct GlassShape<S: Shape>: View {
    var shape: S
    var finish: HotchPrefs.RailFinish = .liquidGlass
    @Environment(\.snapshotRendering) private var snapshot
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var opaque: Bool { reduceTransparency || HMotion.reduceTransparency }

    var body: some View {
        if let solid = finish.solid {
            // A bezel-coloured edge stays pure even while the dials move.
            shape.fill(solid)
        } else if #available(macOS 26.0, *), !snapshot, !opaque {
            // Keep small numbers legible over contrasting windows. The
            // system owns the refraction, highlights and backdrop blur.
            Color.clear.glassEffect(.regular, in: shape)
                .overlay(shape.fill(Dynamic.color(dark: .init(white: 0.01, alpha: 0.48),
                                                  light: .init(white: 1, alpha: 0.35))))
        } else {
            fallback
        }
    }

    private var fallback: some View {
        // ImageRenderer cannot rasterise a material, so renders get a flat
        // stand-in of the same tone.
        shape.fill(snapshot || opaque ? AnyShapeStyle(Dynamic.color(dark: .init(white: 0.075, alpha: opaque ? 1 : 0.96),
                                                          light: .init(white: 0.96, alpha: opaque ? 1 : 0.97)))
                            : AnyShapeStyle(.regularMaterial))
            .overlay(shape.fill(Dynamic.color(dark: .init(white: 0.01, alpha: 0.52), light: .init(white: 1, alpha: 0.35))))
            .overlay(shape.stroke(Dynamic.color(dark: .init(white: 1, alpha: 0.14), light: .init(white: 0, alpha: 0.12)), lineWidth: 0.75))
    }
}

/// One borderless panel hosting the compact card, placed by whichever anchor
/// opened it. Its frame follows the card's size, anchored at the corner the
/// card grows from, so the card never covers more of the screen than it draws.
@MainActor
final class CardPanelController {
    // No window, hosting tree or backing store until the first open.
    private(set) lazy var panel = makePanel()
    let presence = CardPresence()
    let deps: CardDeps
    private var host: FirstMouseHostingView<CardRoot>!
    private(set) var contentSize = CGSize(width: CardMetrics.width, height: 360)
    private var placement: ((CGSize) -> CGRect)?
    private var hideWork: DispatchWorkItem?
    private var shrinkWork: DispatchWorkItem?
    private var shadow: ShadowFollower!
    private var cancellables: Set<AnyCancellable> = []
    /// A shortcut or explicit navigation can hold the card open.
    var pinned = false {
        didSet {
            syncKeyable()
            // Clicking a peek that is already open must also receive Esc.
            if pinned && !oldValue && presence.visible { panel.makeKey() }
        }
    }

    var isShown: Bool { presence.visible }
    var frame: CGRect { panel.frame }
    /// A focused text field (the focus timer's task name) holds the card open.
    var isEditing: Bool {
        panel.isKeyWindow && deps.pages.page == .desk && (!presence.fromRail || panel.firstResponder is NSTextView)
    }

    init(deps: CardDeps) {
        self.deps = deps
    }

    private func makePanel() -> NotchPanel {
        let panel = NotchPanel(contentRect: CGRect(x: 0, y: 0, width: CardMetrics.width, height: 360),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        shadow = ShadowFollower(panel)
        host = FirstMouseHostingView(rootView: CardRoot(presence: presence, deps: deps,
                                                        onSize: { _ in }))
        host.onIntrinsicSizeChange = { [weak self] size in
            MainActor.assumeIsolated { self?.sizeChanged(size) }
        }
        host.autoresizingMask = [.width, .height]
        // Hotch places and sizes these windows itself. Left to its default,
        // the hosting view resizes the window to the content from the
        // bottom-left corner, which pushed a right-anchored pill off screen.
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        deps.pages.$page
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncKeyable() }
            .store(in: &cancellables)
        return panel
    }

    func applyFinish(_ finish: HotchPrefs.RailFinish) {
        guard presence.finish != finish else { return }
        panel.appearance = finish.appearance
        presence.finish = finish
    }

    func show(origin: UnitPoint, alignment: Alignment, showsTabs: Bool, appButtons: Bool = false, fromRail: Bool = false,
              placement: @escaping (CGSize) -> CGRect) {
        hideWork?.cancel()
        hideWork = nil
        shrinkWork?.cancel()
        shrinkWork = nil
        self.placement = placement
        presence.origin = origin
        presence.fromRail = fromRail
        applyFinish(fromRail ? HotchPrefs.shared.railFinish : .liquidGlass)
        presence.alignment = alignment
        presence.showsAppButtons = appButtons
        presence.showsTabs = showsTabs
        presence.mounted = true
        panel.setFrame(placement(contentSize), display: false)
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hideWork == nil else { return }
                self.presence.visible = true
                // Mounting can measure fresh content before this visibility
                // turn. Apply that cached size even if its next measurement
                // is unchanged.
                self.reposition()
                self.syncKeyable()
                // Opened on purpose (shortcut, click): take the keyboard so
                // Esc closes it, without activating Hotch.
                if self.pinned || self.presence.fromRail { self.panel.makeKey() }
            }
        }
        shadow.follow()
    }

    func hide() {
        guard presence.visible || (presence.mounted && hideWork == nil) else { return }
        presence.visible = false
        pinned = false
        panel.keyable = false
        if panel.isKeyWindow { panel.resignKey() }
        shadow.follow(for: 0.2)
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.presence.visible else { return }
                self.panel.orderOut(nil)
                self.presence.mounted = false
                // A detour is not a place to come back to.
                self.deps.pages.usageDetail = nil
                self.deps.pages.macDetail = nil
                self.deps.pages.backpackCard = false
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    /// Moves the card with its anchor (the rail dragged, the pill moved).
    func reposition() {
        guard presence.visible, let placement else { return }
        let target = placement(contentSize)
        if target != panel.frame { panel.setFrame(target, display: true) }
    }

    private func sizeChanged(_ size: CGSize) {
        guard size.width > 1, size.height > 20, presence.mounted else { return }
        let old = contentSize
        // Telemetry can invalidate intrinsic size while every target and the
        // window remain the same size. It must not restart a 60Hz shadow pass
        // or keep postponing a shrink that is already waiting to settle.
        guard size != old else { return }
        contentSize = size
        guard presence.visible, let placement else { return }
        let target = placement(size)
        shrinkWork?.cancel()
        shrinkWork = nil
        guard target != panel.frame else { return }
        shadow.follow()
        if target.height < panel.frame.height - 0.5 {
            // A smaller page eases the card's height down over the section
            // motion. The window follows once it has, so it never clips the
            // card on the way down; the shadow tracks what is drawn meanwhile.
            // Measured against the window, not the last page: a click that
            // lands mid-shrink on a page between the two heights is still a
            // shrink for a window the card has not finished leaving.
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.presence.visible, let placement = self.placement else { return }
                    self.shrinkWork = nil
                    let target = placement(self.contentSize)
                    guard target != self.panel.frame else { return }
                    self.panel.setFrame(target, display: true)
                    self.shadow.follow(for: 0.05)
                }
            }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + CardMetrics.resizeSettle, execute: work)
        } else {
            panel.setFrame(target, display: true)
        }
    }

    /// Clicks on the rail and keyboard shortcuts should both accept Escape.
    /// Floating previews only need a keyboard for the focus timer's text field.
    private func syncKeyable() {
        panel.keyable = presence.visible && (deps.pages.page == .desk || pinned || presence.fromRail)
        if !panel.keyable && panel.isKeyWindow { panel.resignKey() }
    }
}

// MARK: - Screen-edge rail

@MainActor
final class RailState: ObservableObject {
    enum Phase: Equatable { case collapsed, expanded, alert }
    @Published var style: HotchPrefs.RailStyle = .detailed
    @Published var finish: HotchPrefs.RailFinish = .liquidGlass
    @Published var magnificationLevel = 0
    var magnifiesDials: Bool { magnificationLevel > 0 }
    @Published var dialSize = RailLens.standardSize
    @Published var lens = RailLens()
    @Published var canvasAnchor: CGFloat = 0
    @Published var availableLength: CGFloat = .greatestFiniteMagnitude
    var scale: CGFloat { isMinimal ? 1 : RailLens.scale(size: dialSize) }
    @Published var dockHeight = RailController.barSize.height
    var baseSize: CGSize {
        if side == .bottom { return CGSize(width: RailGeometry.bottomWidth, height: dockHeight) }
        return isMinimal ? RailGeometry.handleSize : RailController.tabSize
    }
    var size: CGSize { CGSize(width: baseSize.width * scale, height: baseSize.height * scale) }

    /// Reserve transparent breathing room once. The window and its bezel
    /// edge stay put throughout a sweep, including the first hover frame.
    var canvas: CGSize {
        let base = baseSize
        guard magnifiesDials, !isMinimal else { return base }
        let bottom = side == .bottom
        var result = RailWave.canvas(base: base, bottom: bottom, scale: scale)
        if bottom { result.width = min(result.width, availableLength / scale) }
        else { result.height = min(result.height, availableLength / scale) }
        return result
    }

    var wave: RailWave { RailWave(lens: lens, count: readouts.count, bottom: side == .bottom) }

    var isMinimal: Bool { side != .bottom && style == .minimal }
    @Published var phase: Phase = .collapsed
    @Published var side: HotchPrefs.EdgeSide = .right
    @Published var alert: LiveActivity?
    @Published var dragging = false
    /// The readouts Settings chose, held steady while a card is open.
    @Published var readouts = RailSlotPolicy().targets
    /// Hover affects the artwork alone. A click opens the card.
    @Published var hovering = false
}

/// Refreshes a window's shadow every frame while SwiftUI animates what it
/// draws. The window server builds the shadow from the content once, so
/// without this it lags the shape through every morph.
@MainActor
final class ShadowFollower {
    private weak var window: NSWindow?
    private var timer: Timer?
    private var until = Date.distantPast

    init(_ window: NSWindow) { self.window = window }

    func follow(for duration: TimeInterval = AnchorMotion.settle + 0.08) {
        guard window?.hasShadow == true else { return }
        until = max(until, Date().addingTimeInterval(duration))
        window?.invalidateShadow()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.window?.invalidateShadow()
                if Date() >= self.until {
                    self.timer?.invalidate()
                    self.timer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// Only a change of settings or placement can resize the tab. Opening the
/// card leaves both its surface and its hit target fixed in place.
@MainActor
final class RailController {
    static var tabSize: CGSize { CGSize(width: RailGeometry.width, height: RailGeometry.height) }
    /// Lying along the bottom it is a second, smaller Dock in the space beside
    /// the real one: the same height and the same gap under it, worked out
    /// from the strip macOS keeps clear for the Dock (51pt here: a 44pt Dock
    /// 5pt off the bottom). With the Dock hidden or on a side, those defaults.
    static var barSize: CGSize {
        let screen = Displays.screen(withID: HotchPrefs.shared.railDisplay)
        let height = screen.map { RailPlacement(full: $0.frame, visible: $0.visibleFrame).dockHeight } ?? 44
        return CGSize(width: RailGeometry.bottomWidth, height: height)
    }

    let panel: NotchPanel
    let state = RailState()
    let card: CardPanelController
    private let prefs = HotchPrefs.shared
    private var host: FirstMouseHostingView<RailView>!
    private var shadow: ShadowFollower!
    private var timer: Timer?
    private var movementMonitors: [Any] = []
    private var displayLink: CADisplayLink?
    private var lastFrame: TimeInterval?
    private var localClickMonitor: Any?
    private var outsideSince: Date?
    /// Where the pointer holds the shape, as a share of its size, so the
    /// shape can turn to face another edge without leaving the pointer.
    private var dragStart: (grab: RailPlacement.Grab, reopen: Bool, pinned: Bool)?
    private var parkedAfterDrop: CGPoint?
    private var placement: RailPlacement?
    private(set) var restingFrame = CGRect.zero
    /// Gliding to an edge after a drop or a side change; the pointer watch
    /// and placement refreshes wait for it.
    private var landing = false
    private var placementPending = false
    private var clickMonitor: Any?
    private var slotPolicy = RailSlotPolicy()
    private var focusObservation: AnyCancellable?
    private var readoutObservation: AnyCancellable?
    /// Along the bottom an alert is a label above the bar, in its own window.
    private var label: DockLabel?
    var pointer = PointerSource()

    init(card: CardPanelController) {
        self.card = card
        panel = NotchPanel(contentRect: CGRect(origin: .zero, size: RailController.tabSize),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        shadow = ShadowFollower(panel)
        let deps = card.deps
        host = FirstMouseHostingView(rootView: RailView(
            state: state, pages: deps.pages, store: deps.store, sessionStore: deps.sessionStore,
            system: deps.system, focus: deps.focus,
            onTap: { [weak self] in self?.tapped() },
            onDrag: { [weak self] phase in self?.drag(phase) },
            onMove: { side in HotchPrefs.shared.edgeSide = side },
            onOpenSettings: deps.openSettings))
        host.autoresizingMask = [.width, .height]
        // Hotch places and sizes these windows itself. Left to its default,
        // the hosting view resizes the window to the content from the
        // bottom-left corner, which pushed a right-anchored pill off screen.
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        state.side = prefs.edgeSide
        refreshReadouts()
        focusObservation = deps.focus.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refreshReadouts() }
        // Choosing readouts in Settings, or switching a provider off, changes
        // what the tab shows and how long it is.
        readoutObservation = Publishers.Merge(HotchPrefs.shared.objectWillChange,
                                              AppSettings.shared.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                self?.refreshReadouts()
                self?.pointerMoved()
            }
    }

    /// Settings' choice, less any provider that is switched off.
    private var chosenReadouts: [RailSlotPolicy.Target] {
        HotchPrefs.RailReadout.allCases.compactMap { readout in
            guard prefs.railReadouts.contains(readout) else { return nil }
            if let id = readout.providerID {
                return AppSettings.shared.isEnabled(id) ? .provider(id) : nil
            }
            switch readout {
            case .sessions: return .sessions
            case .memory: return .memory
            case .cpu: return .cpu
            case .claude, .codex, .gemini: return nil
            }
        }
    }

    private func refreshReadouts() {
        // Settings can change size and edge in the same run-loop turn.
        // Do not install new artwork into a window still gliding at the old size.
        guard dragStart == nil, !landing else { placementPending = true; return }
        let layoutChanged = state.dialSize != prefs.dialSize ||
            state.magnifiesDials != (prefs.dialMagnification > 0)
        if state.magnificationLevel != prefs.dialMagnification {
            state.magnificationLevel = prefs.dialMagnification
        }
        if state.dialSize != prefs.dialSize { state.dialSize = prefs.dialSize }
        if state.finish != prefs.railFinish {
            let finish = prefs.railFinish
            panel.appearance = finish.appearance
            state.finish = finish
            label?.applyFinish(finish)
            if card.presence.fromRail { card.applyFinish(finish) }
        }
        slotPolicy.update(chosen: chosenReadouts, focusClock: prefs.railFocusClock,
                          focusActive: card.deps.focus.isRunning, expanded: state.phase == .expanded)
        if state.readouts != slotPolicy.targets { state.readouts = slotPolicy.targets }
        guard layoutChanged || RailGeometry.count != state.readouts.count || state.style != prefs.railStyle else { return }
        state.style = prefs.railStyle
        RailGeometry.count = state.readouts.count
        state.lens = RailLens()
        panel.hasShadow = state.side == .bottom
        placeCanvas()
        if state.phase == .alert { showLabel() }
        if state.phase == .expanded { card.reposition() }
        shadow.follow(for: 0.05)
    }

    /// The display the rail was put on, or the main display.
    var screen: NSScreen? { Displays.screen(withID: prefs.railDisplay) }

    /// An app is full screen on the rail's display: the rail steps aside
    /// (invisible, letting clicks through) and comes back while it is open,
    /// speaking or being moved. Touching the edge reveals the tab for a click.
    var stepAside = false {
        didSet { if stepAside != oldValue { applyVisibility() } }
    }

    private func applyVisibility() {
        let hidden = stepAside && !state.hovering && state.phase == .collapsed && !state.dragging && !landing
        guard !NotchPanel.unseen else { return }
        panel.ignoresMouseEvents = hidden
        guard (panel.alphaValue < 0.5) != hidden else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HMotion.reduceMotion ? 0.01 : (hidden ? 0.2 : 0.14)
            panel.animator().alphaValue = hidden ? 0 : 1
        }
    }

    /// Resolve the display only when it can change. In particular, a hover
    /// frame never needs to rebuild display UUIDs or query the Dock.
    private func configure(_ display: RailPlacement, side: HotchPrefs.EdgeSide) {
        if state.side != side { state.side = side }
        if state.dockHeight != display.dockHeight { state.dockHeight = display.dockHeight }
        let length = display.available(side)
        if state.availableLength != length { state.availableLength = length }
        if panel.hasShadow != (side == .bottom) { panel.hasShadow = side == .bottom }
        placement = display
    }

    /// The tab and transparent lens margin have independent clamps near
    /// corners. Keep the same canvas through pickup, travel and release.
    private func canvas(around tab: CGRect, on display: RailPlacement) -> CGRect {
        let bottom = state.side == .bottom
        let size = state.canvas
        let scaled = CGSize(width: ceil(size.width * state.scale), height: ceil(size.height * state.scale))
        let lift: CGFloat
        switch state.side {
        case .right: lift = display.full.maxX - tab.maxX
        case .left: lift = tab.minX - display.full.minX
        case .bottom: lift = tab.minY - display.full.minY - RailPlacement.gap
        }
        let window = display.frame(side: state.side, size: scaled, center: bottom ? tab.midX : tab.midY, lift: lift)
        let anchor = (bottom ? tab.midX - window.midX : window.midY - tab.midY) / state.scale
        if abs(state.canvasAnchor - anchor) > 0.001 { state.canvasAnchor = anchor }
        return window
    }

    private func destination() -> CGRect? {
        guard let screen else { return nil }
        let display = RailPlacement(full: screen.frame, visible: screen.visibleFrame)
        configure(display, side: prefs.edgeSide)
        restingFrame = display.attached(side: state.side, size: state.size,
                                       offset: state.side == .bottom ? prefs.bottomOffset : prefs.edgeOffset)
        return canvas(around: restingFrame, on: display)
    }

    private func placeCanvas() {
        if let frame = destination() { panel.setFrame(frame, display: true) }
    }

    /// The alert's label, for the motion check's pointer.
    var alertLabelFrame: CGRect { label?.frame ?? .null }

    /// The alert's label on screen, beside the readout it is about (or,
    /// along the bottom, above the bar).
    private var bubbleFrame: CGRect { label?.frame ?? .null }

    func start() {
        state.side = prefs.edgeSide
        panel.hasShadow = state.side == .bottom
        placeCanvas()
        panel.orderFrontRegardless()
        applyVisibility()
        card.deps.system.setDemand(.menuBar, for: "rail")
        // An ignored transparent window cannot use a tracking area to
        // detect entry. Listen for movement in our app and in other apps.
        // Never install monitors in a scripted run.
        if !NotchPanel.unseen {
            panel.acceptsMouseMovedEvents = true
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp, .rightMouseUp, .otherMouseUp]
            let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
            let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                self?.pointerMoved()
                return event
            }
            movementMonitors = [global, local].compactMap { $0 }
        }
        resetTimer()
        tick()
    }

    // The display link reads the latest position once per frame during
    // motion. A slow reconciliation handles Spaces and missing mouse-ups.
    // Keep the short leave deadline only while the card is actually open.
    private func resetTimer() {
        timer?.invalidate()
        let fast = state.phase == .expanded || (!NotchPanel.unseen && movementMonitors.count < 2)
        let timer = Timer(timeInterval: fast ? AnchorMotion.poll : 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.pointerMoved()
            }
        }
        timer.tolerance = fast ? 0.003 : 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func pointerMoved() {
        guard timer != nil, displayLink == nil, !landing, !state.dragging else { return }
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        movementMonitors.forEach { NSEvent.removeMonitor($0) }
        movementMonitors.removeAll()
        landing = false
        dragStart = nil
        state.dragging = false
        removeClickMonitor()
        card.hide()
        label?.hide()
        panel.orderOut(nil)
        stopDisplayLink()
        state.lens = RailLens()
        state.hovering = false
        card.deps.system.setDemand(.idle, for: "rail")
    }

    /// The side or position changed in Settings, the right-click menu or a
    /// drop. A new side glides across rather than jumping.
    func refreshPlacement() {
        guard dragStart == nil, !landing else { placementPending = true; return }
        if state.side != prefs.edgeSide && state.phase != .alert {
            let reopen = state.phase == .expanded
            let pinned = card.pinned
            removeClickMonitor()
            card.hide()
            stopDisplayLink()
            state.dragging = true
            state.lens = RailLens()
            let previous = restingFrame
            guard let target = destination() else { state.dragging = false; return }
            // Turn once, then translate the new artwork as one unit.
            let origin = target.offsetBy(dx: previous.midX - restingFrame.midX, dy: previous.midY - restingFrame.midY)
            panel.setFrame(origin, display: true)
            land(at: target, reopen: reopen, pinned: pinned)
            return
        }
        state.side = prefs.edgeSide
        panel.hasShadow = state.side == .bottom
        placeCanvas()
        if state.phase == .alert { showLabel() }
        card.reposition()
        shadow.follow(for: 0.05)
    }

    // MARK: Phases

    private func set(_ phase: RailState.Phase) {
        outsideSince = nil
        state.phase = phase
        if timer != nil { resetTimer() }
        if phase == .alert { state.lens = RailLens() }
        refreshReadouts()
        applyVisibility()
        showLabel()
    }

    private func showLabel() {
        if state.phase == .alert, let alert = state.alert, let screen {
            if label == nil {
                let label = DockLabel()
                label.onTap = { [weak self] alert in self?.card.deps.actOnAlert(alert) }
                label.applyFinish(state.finish)
                self.label = label
            }
            guard let label else { return }
            let tab = restingFrame
            if state.side == .bottom {
                label.show(alert, over: tab.minX + state.scale * RailView.barCenter(for: alert, readouts: state.readouts),
                           above: tab.maxY + 6, on: screen.frame)
            } else {
                label.show(alert, beside: tab,
                           centerY: !state.isMinimal
                                ? tab.maxY - state.scale * RailView.bubbleCenter(for: alert, readouts: state.readouts)
                                : tab.midY,
                           tabOnRight: state.side == .right, on: screen.frame)
            }
        } else {
            label?.hide()
        }
    }

    func expand(pinned: Bool = false) {
        set(.expanded)
        // Begin yielding to the card on this click, even if the display
        // link stopped while the pointer rested on a magnified dial.
        follow(nil)
        let side = state.side
        card.pinned = pinned
        let edge: RailGeometry.Side = side == .bottom ? .bottom : (side == .right ? .right : .left)
        // Reserve the cap plus header, footer and padding. Every page grows
        // away from one attachment, recalculated only if the rail moves.
        card.show(origin: side == .bottom ? .bottom : (side == .right ? .topTrailing : .topLeading),
                  alignment: side == .bottom ? .bottom : (side == .right ? .topTrailing : .topLeading),
                  showsTabs: true, fromRail: true) { [weak self] size in
            guard let self, let visible = self.screen?.visibleFrame else { return CGRect(origin: .zero, size: size) }
            let column = self.restingFrame
            let attachment = RailGeometry.cardAttachment(rail: column, visible: visible, side: edge,
                                                         maximumHeight: CardMetrics.maxHeight)
            return RailGeometry.cardFrame(size: size, rail: column, visible: visible,
                                          side: edge, attachment: attachment)
        }
        installClickMonitor()
        Haptics.tap()
    }

    func collapse() {
        removeClickMonitor()
        card.hide()
        set(.collapsed)
        pointerMoved()
    }

    /// A pointer click opens a transient card. A second click dismisses it.
    func tapped() {
        guard dragStart == nil, !landing else { return }
        if state.phase == .expanded { collapse() } else { expand() }
    }

    private func setHovering(_ over: Bool) {
        guard state.hovering != over else { return }
        state.hovering = over
        if stepAside { applyVisibility() }
    }

    func toggle() {
        guard dragStart == nil, !landing else { return }
        state.phase == .expanded ? collapse() : expand(pinned: true)
    }

    // MARK: Pointer

    // Stop as soon as the dial settles, even on a long hover.
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrame = nil
    }

    @objc private func displayTick() { tick() }

    private func follow(_ position: CGFloat?) {
        let now = CACurrentMediaTime()
        let prior = state.lens
        guard position != nil || prior.amount > 0 else {
            if displayLink != nil { stopDisplayLink() }
            return
        }
        let limit = RailWave.limit(bottom: state.side == .bottom, base: state.baseSize, canvas: state.canvas)
        let next = HMotion.reduceMotion ? RailLens() : prior.following(
            position, level: state.magnificationLevel, elapsed: now - (lastFrame ?? (now - 0.012)), limit: limit)
        guard next != prior else { stopDisplayLink(); return }
        lastFrame = now
        state.lens = next
        if state.side == .bottom { panel.invalidateShadow() }
        if displayLink == nil {
            let link = panel.displayLink(target: self, selector: #selector(displayTick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    /// Ignore the transparent canvas so that neighbouring windows remain
    /// clickable. Once the lens rises its visible extension also accepts taps.
    func hitTest(_ point: CGPoint, tab: CGRect, tracking: Bool = false) -> Bool {
        if tab.contains(point) { return true }
        guard state.lens.amount > 0, panel.frame.contains(point) else { return false }
        let canvas = state.canvas
        let local = CGPoint(x: (point.x - panel.frame.minX) / state.scale,
                            y: (panel.frame.maxY - point.y) / state.scale)
        return state.wave.contains(local, side: state.side, base: state.baseSize, canvas: canvas,
                                   anchor: state.canvasAnchor, tracking: tracking)
    }

    private func tick() {
        guard !state.dragging, !landing, let placement else { stopDisplayLink(); return }
        let point = pointer.location()
        let tab = restingFrame
        let preview = prefs.previewingMagnification && state.phase == .collapsed && !state.isMinimal
        if state.phase == .collapsed, !state.hovering, state.lens.amount == 0,
           panel.ignoresMouseEvents, !preview, parkedAfterDrop == nil,
           !tab.insetBy(dx: -1, dy: -RailPlacement.gap).contains(point) {
            stopDisplayLink()
            return
        }
        let hit = hitTest(point, tab: tab)
        let buttons = pointer.buttons()
        if !NotchPanel.unseen, buttons == 0 {
            let ignore = !hit ||
                (stepAside && !state.hovering && state.phase == .collapsed)
            if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
        }
        switch state.phase {
        case .collapsed, .alert:
            if preview {
                setHovering(false)
                follow(state.magnifiesDials ? CGFloat(max(0, state.readouts.count - 1) / 2) : nil)
                return
            }
            guard buttons == 0 else { stopDisplayLink(); return }
            if let parkedAfterDrop {
                guard hypot(parkedAfterDrop.x - point.x, parkedAfterDrop.y - point.y) > 3 else { return }
                self.parkedAfterDrop = nil
            }
            let bottom = state.side == .bottom
            let atBottom = bottom && point.y >= placement.full.minY && point.y < tab.minY &&
                point.x >= tab.minX && point.x < tab.maxX
            let onAlert = state.phase == .alert && bubbleFrame.insetBy(dx: -2, dy: -4).contains(point)
            let atEdge: Bool
            switch state.side {
            case .left: atEdge = point.x < tab.minX + 6
            case .right: atEdge = point.x >= tab.maxX - 6
            case .bottom: atEdge = point.y < tab.minY + 6
            }
            let visible = !stepAside || state.hovering || atEdge || state.phase == .alert
            let crossing = state.hovering && !hit && hitTest(point, tab: tab, tracking: true)
            let over = (hit || crossing || atBottom) && !onAlert && visible
            setHovering(over)
            var position: CGFloat?
            if over, state.magnifiesDials, !state.isMinimal, state.phase == .collapsed {
                let along = bottom ? point.x - panel.frame.minX : panel.frame.maxY - point.y
                position = RailWave.cursor(at: along / state.scale, side: state.side,
                                           count: state.readouts.count, amount: state.lens.amount,
                                           base: state.baseSize, canvas: state.canvas, anchor: state.canvasAnchor)
            }
            follow(position)
        case .expanded:
            setHovering(false)
            follow(nil)
            let inside = tab.insetBy(dx: -8, dy: -10).contains(point)
                || (card.isShown && (card.frame.insetBy(dx: -10, dy: -10).contains(point)
                    || RailGeometry.hoverBridgeContains(point, rail: tab, card: card.frame)))
            if inside || card.pinned || card.isEditing {
                outsideSince = nil
            } else if let since = outsideSince {
                if Date().timeIntervalSince(since) >= AnchorMotion.leave { collapse() }
            } else {
                outsideSince = Date()
            }
        }
    }

    /// Read the final pointer again on mouse-up. AppKit may coalesce the
    /// last movement, especially on a quick drag across the screen.
    func drag(_ phase: RailView.DragPhase) {
        guard state.phase != .alert, !landing, let placement else { return }
        let mouse = pointer.location()
        guard let screen = Displays.screen(containing: mouse) ?? screen else { return }
        let display = RailPlacement(full: screen.frame, visible: screen.visibleFrame)
        if dragStart == nil {
            guard case .changed(let delta) = phase else { return }
            let press = CGPoint(x: mouse.x - delta.width, y: mouse.y + delta.height)
            let grab = RailPlacement.Grab(press: press, tab: restingFrame, side: state.side, display: placement)
            dragStart = (grab, state.phase == .expanded, card.pinned)
            stopDisplayLink()
            state.dragging = true
            state.lens = RailLens()
            setHovering(false)
            removeClickMonitor()
            card.hide()
        }
        guard let start = dragStart else { return }
        let side = display.nearest(to: mouse, keeping: state.side)
        configure(display, side: side)
        let tab = start.grab.frame(at: mouse, side: side, size: state.size, display: display)
        let frame = canvas(around: tab, on: display)
        panel.setFrame(frame, display: true)
        guard case .ended = phase else { return }
        dragStart = nil
        parkedAfterDrop = mouse
        prefs.railDisplay = Displays.id(of: screen)
        let offset = display.offset(of: tab, side: side)
        if side == .bottom { prefs.bottomOffset = offset } else { prefs.edgeOffset = offset }
        prefs.edgeSide = side
        guard let target = destination() else { state.dragging = false; return }
        land(at: target, reopen: start.reopen, pinned: start.pinned)
    }

    private func land(at target: CGRect, reopen: Bool, pinned: Bool) {
        landing = true
        state.phase = reopen ? .expanded : .collapsed
        let finish: () -> Void = { [weak self] in
            guard let self, self.landing else { return }
            self.landing = false
            self.state.dragging = false
            if self.placementPending {
                self.placementPending = false
                self.refreshReadouts()
                self.placeCanvas()
            }
            self.applyVisibility()
            self.pointerMoved()
            Haptics.tap()
            if reopen {
                if pinned || self.restingFrame.insetBy(dx: -6, dy: -6).contains(self.pointer.location()) {
                    self.expand(pinned: pinned)
                } else {
                    self.collapse()
                }
            }
        }
        if HMotion.reduceMotion || (abs(panel.frame.minX - target.minX) < 1 && abs(panel.frame.minY - target.minY) < 1) {
            panel.setFrame(target, display: true)
            // Keep the gesture's mouse-up from also opening the card.
            DispatchQueue.main.async { finish() }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = AnchorMotion.glide
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
                panel.animator().setFrame(target, display: true)
            } completionHandler: {
                MainActor.assumeIsolated { finish() }
            }
        }
    }

    // MARK: Alerts

    /// An alert label can appear beside the resting tab.
    func present(_ activity: LiveActivity, done: @escaping () -> Void) {
        guard state.phase == .collapsed, dragStart == nil, !landing else { done(); return }
        // With a visible quiet tab the persistent badge already conveys
        // this request. Still surface timers, warnings and full-screen alerts.
        if state.isMinimal, !stepAside,
           activity.key.hasPrefix("need-"),
           card.deps.sessionStore.sessions.contains(where: {
               $0.activity == .needsInput && activity.key == "need-\($0.id)"
           }) {
            done()
            return
        }
        state.alert = activity
        set(.alert)
        DispatchQueue.main.asyncAfter(deadline: .now() + activity.hold) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { done(); return }
                if self.state.phase == .alert { self.set(.collapsed) }
                DispatchQueue.main.asyncAfter(deadline: .now() + AnchorMotion.settle) {
                    MainActor.assumeIsolated {
                        self.state.alert = nil
                        done()
                    }
                }
            }
        }
    }

    // MARK: Outside clicks

    private func installClickMonitor() {
        removeClickMonitor()
        clickMonitor = pointer.watchClicks { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state.phase == .expanded else { return }
                let point = self.pointer.location()
                if !self.restingFrame.contains(point) && !self.card.frame.contains(point) {
                    self.collapse()
                }
            }
        }
        guard !NotchPanel.unseen else { return }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.panel && event.window !== self.card.panel {
                self.collapse()
            }
            return event
        }
    }

    private func removeClickMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        clickMonitor = nil
        localClickMonitor = nil
    }
}

struct RailView: View {
    enum DragPhase { case changed(CGSize), ended }

    @ObservedObject var state: RailState
    @ObservedObject var pages: PopoverPageModel
    @ObservedObject var store: UsageStore
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var system: SystemMonitor
    var focus: FocusStore? = nil
    /// The whole tab is one control: it opens and closes the card, which has
    /// its own tabs for moving between pages.
    let onTap: () -> Void
    let onDrag: (DragPhase) -> Void
    var onMove: (HotchPrefs.EdgeSide) -> Void = { _ in }
    var onOpenSettings: () -> Void = {}
    @ObservedObject private var settings = AppSettings.shared

    /// Lying along the bottom edge beside the Dock, rather than standing on
    /// a side.
    private var bottom: Bool { state.side == .bottom }
    private var mode: UsageDisplayMode { settings.displayMode }
    private var size: CGSize { state.canvas }

    // MARK: Metrics

    /// A long, tangent curve lets the rail flow out of the display edge.
    static let taper = RailGeometry.taper
    static let ringLine: CGFloat = 2
    static let valueHeight: CGFloat = 13
    private var ringToValue: CGFloat { bottom ? 0 : 1 }
    // Leave space over the ring even beside a 44pt Dock.
    private var ringSize: CGFloat { RailWave.diameter(bottom: bottom) }
    private var ringLine: CGFloat { Self.ringLine }
    // Preserve type and symbol detail through the largest lens transform.
    private let resolution: CGFloat = 3

    /// The slot an alert is about, so its label sits level with it: sessions
    /// for an agent, the provider for a plan limit, memory or CPU for the Mac.
    static func slot(for alert: LiveActivity?, in readouts: [RailSlotPolicy.Target]) -> Int? {
        let key = alert?.key ?? ""
        let candidates: [RailSlotPolicy.Target]
        if key.hasPrefix("need-") || key.hasPrefix("done-") {
            candidates = [.sessions]
        } else if key.hasPrefix("limit-") {
            let provider = key.dropFirst("limit-".count).split(separator: "-").first.map(String.init) ?? ""
            candidates = [.provider(provider)]
        } else if key == "mem" {
            candidates = [.memory]
        } else if key == "thermal" {
            candidates = [.cpu, .memory]
        } else if key == "focus" {
            candidates = [.focus]
        } else {
            candidates = []
        }
        return candidates.lazy.compactMap { readouts.firstIndex(of: $0) }.first
    }

    static func bubbleCenter(for alert: LiveActivity?, readouts: [RailSlotPolicy.Target]) -> CGFloat {
        slot(for: alert, in: readouts).map { RailGeometry.center($0) } ?? RailGeometry.height / 2
    }

    static func barCenter(for alert: LiveActivity?, readouts: [RailSlotPolicy.Target]) -> CGFloat {
        slot(for: alert, in: readouts).map { RailGeometry.center($0, bottom: true) } ?? RailGeometry.bottomWidth / 2
    }

    // MARK: Body

    @ViewBuilder
    private func outline(_ wave: RailWave) -> some View {
        if state.isMinimal {
            Capsule().fill(needsYou ? HP.amber : (state.finish.solid ?? HP.text2))
                .padding(.horizontal, 1)
        } else {
            let base = state.baseSize
            let surface = CGSize(width: base.width + (bottom ? wave.extensionLength : 0),
                                 height: base.height + (bottom ? 0 : wave.extensionLength))
            let shift = wave.offset(bottom: bottom, base: base, canvas: size, anchor: state.canvasAnchor)
            let shape = RailSurface(side: state.side, base: surface)
            GlassShape(shape: shape, finish: state.finish)
                .overlay { shape.fill(stateTint) }
                .offset(x: bottom ? shift : 0, y: bottom ? 0 : shift)
                .animation(response, value: engaged)
        }
    }

    /// Glass brightens only for a card or alert. Browsing moves the dials alone.
    private var engaged: Bool {
        !state.dragging && state.phase != .collapsed
    }

    private var response: Animation? {
        guard !HMotion.reduceMotion else { return nil }
        return engaged ? .spring(duration: 0.23, bounce: 0.12) : .easeOut(duration: 0.18)
    }

    private var stateTint: Color {
        engaged && state.finish == .liquidGlass ? HP.tile : .clear
    }

    var body: some View {
        let wave = state.wave
        Button(action: onTap) {
            ZStack {
                outline(wave)
                if !state.isMinimal {
                    dialReadouts(wave)
                    if state.hovering, state.phase == .collapsed, state.lens.amount > 0, !wave.cells.isEmpty {
                        hoverName(wave)
                    }
                } else if needsYou {
                    Image(systemName: "exclamationmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(state.scale)
        .frame(width: size.width * state.scale, height: size.height * state.scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hotch")
        .accessibilityValue(summary)
        .accessibilityHint(state.phase == .expanded ? "Closes the card" : "Opens the card. Drag to move it.")
        // Simultaneous, so a drag can start on a section icon too: the whole
        // rail is the handle.
        .simultaneousGesture(DragGesture(minimumDistance: 3)
            .onChanged { value in if state.phase != .alert { onDrag(.changed(value.translation)) } }
            .onEnded { _ in onDrag(.ended) })
        .contextMenu {
            ForEach(HotchPrefs.EdgeSide.allCases.filter { $0 != state.side }) { side in
                Button("Move to \(side.label) Edge") { onMove(side) }
            }
            Divider()
            Button("Hotch Settings…") { onOpenSettings() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: windowCorner)
    }

    private var windowCorner: Alignment {
        switch state.side {
        case .right: return .topTrailing
        case .left: return .topLeading
        case .bottom: return .bottom
        }
    }

    private var readoutWidth: CGFloat { bottom ? RailGeometry.slot : RailGeometry.width }

    private func dialReadouts(_ wave: RailWave) -> some View {
        let base = state.baseSize
        let face = Dynamic.color(dark: .init(white: 0.075, alpha: 1), light: .white)
        return ForEach(Array(state.readouts.enumerated()), id: \.element) { index, target in
            let cell = wave.cells[index]
            let faceY = -(Self.valueHeight + ringToValue) / 2 * (1 - cell.tuck)
            sectionVisual(target, tuck: cell.tuck)
                .background {
                    // The backing ends under the track itself. No extra rim,
                    // even over a bright window or a translucent Dock.
                    Circle().fill(face)
                        .frame(width: diameter(cell.tuck), height: diameter(cell.tuck))
                        .shadow(color: .black.opacity(0.27), radius: 2, y: 1)
                        .opacity(min(1, cell.growth * 5))
                        .offset(y: faceY)
                }
                .transaction { $0.animation = nil }
                .scaleEffect(cell.artworkScale)
                .position(wave.position(cell, side: state.side, base: base, canvas: size, anchor: state.canvasAnchor))
        }
    }

    private func hoverName(_ wave: RailWave) -> some View {
        let index = min(wave.cells.count - 1, Int(state.lens.position.rounded()))
        let name: String = switch state.readouts[index] {
        case .provider(let id): store.usages.first { $0.providerID == id }?.displayName ?? Fmt.humanize(key: id)
        case .sessions: "Sessions"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .focus: "Focus"
        }
        let cell = wave.cells[index]
        let p = wave.position(cell, side: state.side, base: state.baseSize, canvas: size, anchor: state.canvasAnchor)
        let scale = state.scale
        let base = state.baseSize
        let depth = bottom ? size.height - p.y : state.side == .right ? size.width - p.x : p.x
        let edge = max(cell.radius, (bottom ? base.height : base.width) - depth) + (bottom ? 25 : 12) / scale
        let x = bottom ? min(size.width - 48 / scale, max(48 / scale, p.x)) :
            state.side == .right ? p.x - edge : p.x + edge
        let alignment: Alignment = bottom ? .center : state.side == .right ? .trailing : .leading
        return Text(name)
            .font(.system(size: 13))
            .foregroundStyle(HP.text)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 11)
            .frame(maxWidth: 94, minHeight: 26, maxHeight: 26)
            .fixedSize(horizontal: true, vertical: false)
            .background {
                let shape = RailNameShape(side: state.side)
                GlassShape(shape: shape, finish: .liquidGlass)
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            }
            .scaleEffect(1 / scale, anchor: bottom ? .center : state.side == .right ? .trailing : .leading)
            .frame(width: bottom ? 100 : 0, height: 26, alignment: alignment)
            .position(x: x, y: bottom ? p.y - edge : p.y)
            .opacity(min(1, state.lens.amount / 0.24))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    private var summary: String {
        var values = state.readouts.map(sectionValue).filter { !$0.isEmpty }
        if needsYou && !state.readouts.contains(.sessions) { values.insert("Session needs input", at: 0) }
        return values.joined(separator: " \u{00B7} ")
    }

    private var memoryPercent: Double? {
        guard let memory = system.latest?.memory, memory.totalBytes > 0 else { return nil }
        return mode.meterPercent(memory.usedPercent)
    }

    private var cpuPercent: Double? {
        guard let used = system.latest?.cpu.total, used.isFinite else { return nil }
        return mode.meterPercent(used)
    }

    /// Pressure remains a warning even when the dial shows available memory.
    private func memoryReadout(_ tuck: CGFloat) -> some View {
        let memory = system.latest?.memory
        let color: Color = switch memory?.pressure {
        case .critical: HP.red
        case .warning: HP.amber
        case .normal: HP.memory
        case nil: HP.text2
        }
        return readout(memoryPercent.map(SysFmt.percent), unit: "%", tuck: tuck,
                       tint: memory?.pressure == .critical ? HP.red : HP.text) {
            ring(memoryPercent.map { $0 / 100 }, color: color, tuck: tuck) { icon("memorychip", color: $0) }
        }
    }

    private func cpuReadout(_ tuck: CGFloat) -> some View {
        let cpu = cpuPercent
        return readout(cpu.map { SysFmt.percent($0) }, unit: "%", tuck: tuck, tint: HP.text) {
            ring(cpu.map { $0 / 100 }, color: HP.cpu, tuck: tuck) { icon("cpu", color: $0) }
        }
    }

    /// A provider's tightest plan window, around its mark.
    private func providerReadout(_ providerID: String, tuck: CGFloat) -> some View {
        let tight = tightest(providerID)
        let identity = ProviderIdentity.identity(for: providerID)
        let critical = tight?.isCritical ?? false
        return readout(tight.flatMap { $0.percent(mode) }.map(SysFmt.percent), unit: "%", tuck: tuck,
                       tint: critical ? HP.red : HP.text) {
            ring(tight.flatMap { $0.fillShare(mode) }, color: critical ? HP.red : identity.accent, tuck: tuck) { color in
                BrandMark(kind: identity.mark, size: 12, tint: color)
            }
        }
    }

    private func tightest(_ providerID: String) -> UsageWindow? {
        store.usages.first { $0.providerID == providerID }?.tightestWindow
    }

    /// Active sessions, one short arc each (amber waits on you), so a count
    /// never reads as a percentage.
    private func sessionReadout(_ tuck: CGFloat) -> some View {
        let live = sessionStore.sessions
            .filter { $0.activity <= .shell }
            .sorted { $0.activity < $1.activity }
        let colors = live.prefix(Self.sessionSlots).map { session in
            session.activity == .needsInput ? HP.amber : ProviderIdentity.identity(for: session.providerID).accent
        }
        return readout("\(live.count)", unit: nil, tuck: tuck,
                       tint: needsYou ? HP.amber : (live.isEmpty ? HP.text3 : HP.text)) {
            ZStack {
                // While a session waits on you the track itself turns amber,
                // so a label missed while it showed still leaves a cue, with
                // nothing drawn outside the ring to crowd the count below.
                Circle().stroke(needsYou ? HP.amber.opacity(0.3) : HP.track, lineWidth: ringLine)
                ForEach(Array(colors.enumerated()), id: \.offset) { index, color in
                    let span = 1 / Double(Self.sessionSlots)
                    Circle()
                        .trim(from: Double(index) * span + 0.02, to: Double(index + 1) * span - 0.02)
                        .stroke(color, style: StrokeStyle(lineWidth: ringLine, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                icon("terminal", color: needsYou ? HP.amber : (colors.first ?? HP.text2))
                    .offset(y: -5.9 * tuck)
            }
            .frame(width: diameter(tuck), height: diameter(tuck))
        }
    }

    static let sessionSlots = 6

    private func diameter(_ tuck: CGFloat) -> CGFloat {
        ringSize + (RailWave.faceRadius * 2 - ringSize) * tuck
    }

    /// Tuck the value into the open arc as the dial leaves the tab. Both
    /// pieces stay on one face without a separate label or moving border.
    private func readout<Ring: View>(_ number: String?, unit: String?, tuck: CGFloat, tint: Color,
                                     @ViewBuilder ring: () -> Ring) -> some View {
        let restY = (ringSize + ringToValue) / 2
        let labelWidth = readoutWidth + (24 - readoutWidth) * min(1, tuck * 3)
        return ZStack {
            ring()
                .offset(y: -(Self.valueHeight + ringToValue) / 2 * (1 - tuck))
            Group {
                if let number {
                    Text(number).foregroundStyle(tint)
                        + Text(unit ?? "").font(.system(size: 9.5 * resolution, weight: .medium))
                            .foregroundStyle(tint.opacity(0.83))
                } else {
                    Text("–").foregroundStyle(HP.text3)
                }
            }
            .font(.system(size: (bottom ? 11 : 11.5) * resolution, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .frame(width: resolution * labelWidth)
            .scaleEffect((1 - 0.1 * tuck) / resolution)
            .frame(width: readoutWidth, height: Self.valueHeight)
            .offset(y: restY + (5.9 - restY) * tuck)
        }
        .frame(width: readoutWidth, height: ringSize + ringToValue + Self.valueHeight)
    }

    private func ring<Center: View>(_ share: Double?, color: Color, tuck: CGFloat,
                                    @ViewBuilder center: (Color) -> Center) -> some View {
        let dial = RailDial(share: share, bottom: bottom, tuck: tuck)
        let size = diameter(tuck)
        let origin = CGPoint(x: size / 2, y: size / 2)
        let stroke = StrokeStyle(lineWidth: ringLine, lineCap: .round)
        func arc(to angle: Double) -> Path {
            var p = Path()
            p.addArc(center: origin, radius: dial.radius, startAngle: .degrees(dial.start),
                     endAngle: .degrees(angle), clockwise: false)
            return p
        }
        return ZStack {
            arc(to: dial.start + dial.sweep).stroke(HP.track, style: stroke)
            if let marker = dial.marker {
                if dial.end > dial.start {
                    arc(to: dial.end).stroke(color, style: stroke)
                }
                // Avoid a second pulse on all the dots when a single dial
                // is being magnified. Sensor ticks move the dot immediately.
                Circle().fill(color)
                    .frame(width: 5.3, height: 5.3)
                    .overlay { Circle().strokeBorder(Dynamic.color(dark: .black, light: .white), lineWidth: 0.55) }
                    .offset(x: marker.x, y: marker.y)
            }
            center(dial.fraction == nil ? HP.text2 : color)
                .offset(y: -5.9 * tuck)
        }
        .frame(width: size, height: size)
        .transaction { $0.animation = nil }
    }

    private func icon(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11 * resolution, weight: .semibold))
            .fixedSize()
            .scaleEffect(1 / resolution)
            .frame(width: 14, height: 14)
            .foregroundStyle(color)
    }

    private var needsYou: Bool { sessionStore.needsInputCount > 0 }

    // MARK: Section targets

    @ViewBuilder
    private func sectionVisual(_ target: RailSlotPolicy.Target, tuck: CGFloat) -> some View {
        switch target {
        case .provider(let id): providerReadout(id, tuck: tuck)
        case .sessions: sessionReadout(tuck)
        case .memory: memoryReadout(tuck)
        case .cpu: cpuReadout(tuck)
        case .focus:
            if let focus {
                AnchorFocusReadout(focus: focus, style: .rail, railWidth: readoutWidth + (24 - readoutWidth) * tuck,
                                   artworkScale: resolution)
                    .scaleEffect(1 / resolution)
                    .frame(width: readoutWidth, height: RailGeometry.slot)
            } else {
                Image(systemName: "timer").font(.system(size: 12, weight: .semibold)).foregroundStyle(HP.text3)
            }
        }
    }

    private func sectionValue(_ target: RailSlotPolicy.Target) -> String {
        switch target {
        case .provider(let id):
            let name = store.usages.first { $0.providerID == id }?.displayName ?? Fmt.humanize(key: id)
            return tightest(id).flatMap { $0.percent(mode) }
                .map { "\(name) \(SysFmt.percent($0))% \(mode == .used ? "used" : "left")" } ?? "\(name) usage unavailable"
        case .sessions:
            let count = sessionStore.sessions.filter { $0.activity <= .shell }.count
            return "\(count) active session\(count == 1 ? "" : "s")" + (needsYou ? ", one needs you" : "")
        case .memory:
            return memoryPercent.map { "Memory \(SysFmt.percent($0))% \(mode.unit)" } ?? "Memory unavailable"
        case .cpu:
            return cpuPercent.map { "CPU \(SysFmt.percent($0))% \(mode == .used ? "used" : "idle")" } ?? "CPU unavailable"
        case .focus:
            guard let focus, let time = AnchorFocusClock.readout(focus) else { return "No timer running" }
            return "Focus \(time.value) \(time.caption)"
        }
    }
}

/// The small pointer is part of the same material as the name.
private struct RailNameShape: Shape {
    let side: HotchPrefs.EdgeSide

    func path(in rect: CGRect) -> Path {
        let path = Path(roundedRect: rect, cornerRadius: 12, style: .continuous)
        func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            switch side {
            case .bottom: CGPoint(x: rect.midX + u, y: rect.maxY + v)
            case .right: CGPoint(x: rect.maxX + v, y: rect.midY + u)
            case .left: CGPoint(x: rect.minX - v, y: rect.midY + u)
            }
        }
        var tip = Path()
        tip.move(to: point(-7, -2))
        tip.addCurve(to: point(0, 5), control1: point(-3, 0), control2: point(-2, 5))
        tip.addCurve(to: point(7, -2), control1: point(2, 5), control2: point(3, 0))
        tip.closeSubpath()
        return path.union(tip)
    }
}

/// A constant-depth tab with tangent shoulders at the display edge.
struct RailSurface: Shape {
    let side: HotchPrefs.EdgeSide
    let base: CGSize

    func path(in rect: CGRect) -> Path {
        let bottom = side == .bottom
        let length = bottom ? base.width : base.height
        let depth = bottom ? base.height : base.width
        let start = (bottom ? rect.midX : rect.midY) - length / 2
        func pt(_ along: CGFloat, _ inward: CGFloat) -> CGPoint {
            switch side {
            case .right, .left: CGPoint(x: rect.maxX - inward, y: start + along)
            case .bottom: CGPoint(x: start + along, y: rect.maxY - inward)
            }
        }
        let radius: CGFloat = 15
        let k = radius * 0.552285
        let t = min(RailGeometry.taper, length / 3.2)
        let upper = t * 0.56
        let lower = t * 0.68
        var p = Path()
        if bottom {
            p.move(to: pt(radius, 0))
            p.addCurve(to: pt(0, radius), control1: pt(radius - k, 0), control2: pt(0, radius - k))
            p.addLine(to: pt(0, depth - radius))
            p.addCurve(to: pt(radius, depth), control1: pt(0, depth - radius + k), control2: pt(radius - k, depth))
        } else {
            p.move(to: pt(0, -1))
            p.addLine(to: pt(0, 0))
            p.addCurve(to: pt(upper, depth * 0.45), control1: pt(upper * 0.73, 0), control2: pt(upper, t * 0.4))
            p.addCurve(to: pt(t * 1.5, depth), control1: pt(upper, depth - t * 0.36),
                       control2: pt(upper + t * 0.3, depth))
        }

        if bottom {
            p.addLine(to: pt(length - radius, depth))
            p.addCurve(to: pt(length, depth - radius), control1: pt(length - radius + k, depth),
                       control2: pt(length, depth - radius + k))
            p.addLine(to: pt(length, radius))
            p.addCurve(to: pt(length - radius, 0), control1: pt(length, radius - k),
                       control2: pt(length - radius + k, 0))
        } else {
            p.addLine(to: pt(length - t * 1.75, depth))
            p.addCurve(to: pt(length - lower, depth * 0.45),
                       control1: pt(length - lower - t * 0.3, depth), control2: pt(length - lower, depth - t * 0.36))
            p.addCurve(to: pt(length, 0), control1: pt(length - lower, t * 0.4), control2: pt(length - lower * 0.73, 0))
            // Close outside the screen so there is no hairline along the bezel.
            p.addLine(to: pt(length, -1))
        }
        p.closeSubpath()
        if side == .left {
            return p.applying(.init(translationX: rect.midX * 2, y: 0).scaledBy(x: -1, y: 1))
        }
        return p
    }
}

/// The bottom bar's alert: a small glass label floating above the bar, over
/// the readout it is about, the way the Dock names an app above its icon.
/// Its own window, so the bar never changes shape and the label can be
/// wider than the bar.
@MainActor
final class DockLabel {
    private let panel: NotchPanel
    private let state = DockLabelState()
    private var host: FirstMouseHostingView<DockLabelView>!
    private var hideWork: DispatchWorkItem?
    var onTap: (LiveActivity) -> Void = { _ in }

    init() {
        panel = NotchPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 28),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        host = FirstMouseHostingView(rootView: DockLabelView(state: state, onTap: { [weak self] alert in
            self?.onTap(alert)
        }))
        host.sizingOptions = [.intrinsicContentSize]
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
    }

    var frame: CGRect { state.visible ? panel.frame : .zero }

    func applyFinish(_ finish: HotchPrefs.RailFinish) {
        panel.appearance = finish.appearance
        state.finish = finish
    }

    /// Beside a tab standing on a side edge, centred on the readout the alert
    /// is about. The gap keeps it a label rather than part of the tab.
    func show(_ alert: LiveActivity, beside tab: CGRect, centerY: CGFloat, tabOnRight: Bool,
              on screen: CGRect) {
        hideWork?.cancel()
        state.alert = alert
        state.growsFrom = tabOnRight ? .trailing : .leading
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let gap: CGFloat = 8
        let x = tabOnRight ? tab.minX - gap - size.width : tab.maxX + gap
        let y = min(max(centerY - size.height / 2, screen.minY + 5), screen.maxY - size.height - 5)
        panel.setFrame(CGRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        withAnimation(AnchorMotion.morph) { state.visible = true }
    }

    func show(_ alert: LiveActivity, over x: CGFloat, above y: CGFloat, on screen: CGRect) {
        hideWork?.cancel()
        state.alert = alert
        state.growsFrom = .bottom
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let left = min(max(x - size.width / 2, screen.minX + 5), screen.maxX - size.width - 5)
        panel.setFrame(CGRect(x: left, y: y, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        withAnimation(AnchorMotion.morph) { state.visible = true }
    }

    func hide() {
        guard state.visible else { return }
        withAnimation(.easeIn(duration: 0.15)) { state.visible = false }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.state.visible else { return }
                self.panel.orderOut(nil)
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}

@MainActor
final class DockLabelState: ObservableObject {
    @Published var alert: LiveActivity?
    @Published var finish: HotchPrefs.RailFinish = .liquidGlass
    @Published var visible = false
    /// The edge it grows out of: the bar below it, or the tab beside it.
    @Published var growsFrom: UnitPoint = .bottom
}

struct DockLabelView: View {
    @ObservedObject var state: DockLabelState
    var onTap: (LiveActivity) -> Void = { _ in }
    @Environment(\.snapshotRendering) private var snapshot

    // Some alerts supply white text for the black camera notch.
    private func ink(_ color: Color) -> Color {
        color == .white ? HP.text : color
    }

    var body: some View {
        Group {
            if let a = state.alert {
                HStack(spacing: 7) {
                    switch a.icon {
                    case .brand(let id):
                        let identity = ProviderIdentity.identity(for: id)
                        BrandMark(kind: identity.mark, size: 12, tint: identity.accent)
                    case .symbol(let name):
                        Image(systemName: name).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink(a.tint))
                    }
                    Text(a.leading).foregroundStyle(HP.text)
                    if a.dot { Circle().fill(ink(a.trailingTint)).frame(width: 5, height: 5) }
                    Text(a.trailing).foregroundStyle(ink(a.trailingTint))
                }
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 28)
                .modifier(LabelGlass(snapshot: snapshot, finish: state.finish))
                .contentShape(Capsule())
                .onTapGesture { onTap(a) }
                .help("Click to go to it")
            }
        }
        .scaleEffect(state.visible ? 1 : 0.92, anchor: state.growsFrom)
        .offset(x: state.visible ? 0 : (state.growsFrom == .trailing ? 6 : (state.growsFrom == .leading ? -6 : 0)),
                y: state.visible || state.growsFrom != .bottom ? 0 : 4)
        .opacity(state.visible ? 1 : 0)
    }
}

/// The Dock's own glass on macOS 26 and later; Hotch's glass before that.
private struct LabelGlass: ViewModifier {
    var snapshot: Bool
    var finish: HotchPrefs.RailFinish
    func body(content: Content) -> some View {
        if let solid = finish.solid {
            content.background(Capsule().fill(solid))
        } else if #available(macOS 26.0, *), !snapshot, !HMotion.reduceTransparency {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(GlassShape(shape: Capsule()))
        }
    }
}

/// The plan window closest to its limit, across every provider: what the
/// rail tab, the pill and the orb all lead with.
@MainActor
func tightestWindow(in store: UsageStore) -> (ProviderUsage, UsageWindow)? {
    var best: (ProviderUsage, UsageWindow)?
    for u in store.usages {
        for w in u.windows where (w.consumedPercent ?? -1) > (best?.1.consumedPercent ?? -1) {
            best = (u, w)
        }
    }
    return best
}

// MARK: - Floating pill and orb

@MainActor
final class FloatState: ObservableObject {
    enum Style { case pill, orb }
    @Published var style: Style = .pill
    @Published var alert: LiveActivity?
    @Published var dragging = false
    /// Hangs from the right: grows leftward, the orb's ring stays right.
    @Published var right = true
    /// Too near the bottom of the screen to grow down: grows up instead.
    @Published var growsUp = false
}

/// A small floating object you can put anywhere. The pill reads like a status
/// line; the orb is a single ring, chat-head style. Hover either and the card
/// opens beside it; drag it and it snaps to the nearer side on release.
@MainActor
final class FloatController {
    let panel: NotchPanel
    let state = FloatState()
    let card: CardPanelController
    private let prefs = HotchPrefs.shared
    private var host: FirstMouseHostingView<FloatView>!
    private var timer: Timer?
    private var insideSince: Date?
    private var outsideSince: Date?
    private var size = CGSize(width: 200, height: 30)
    private var dragStart: (mouse: CGPoint, origin: CGPoint)?
    private var clickMonitor: Any?
    private var shrinkWork: DispatchWorkItem?
    private var shadow: ShadowFollower!
    private static let margin: CGFloat = 12

    init(card: CardPanelController, style: FloatState.Style) {
        self.card = card
        state.style = style
        panel = NotchPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 30),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        shadow = ShadowFollower(panel)
        let deps = card.deps
        host = FirstMouseHostingView(rootView: FloatView(
            state: state, store: deps.store, sessionStore: deps.sessionStore, system: deps.system, focus: deps.focus,
            onSize: { _ in },
            onDrag: { [weak self] ended in self?.drag(ended: ended) },
            onTap: { [weak self] in
                guard let self else { return }
                if let alert = self.state.alert { self.card.deps.actOnAlert(alert) } else { self.toggle() }
            }))
        host.onIntrinsicSizeChange = { [weak self] size in
            MainActor.assumeIsolated { self?.sizeChanged(size) }
        }
        host.autoresizingMask = [.width, .height]
        // Hotch places and sizes these windows itself. Left to its default,
        // the hosting view resizes the window to the content from the
        // bottom-left corner, which pushed a right-anchored pill off screen.
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
    }

    /// The display the pill or orb was put on, or the main display.
    var screen: NSScreen? { Displays.screen(withID: prefs.floatDisplay) }
    private var visible: CGRect { screen?.visibleFrame ?? .zero }

    /// An app is full screen on this display: the pill or orb steps aside,
    /// and comes back while the card is open or it has something to say.
    var stepAside = false {
        didSet { if stepAside != oldValue { applyVisibility() } }
    }

    private var hiddenForFullscreen: Bool { stepAside && !card.isShown && state.alert == nil && !state.dragging }

    private func applyVisibility() {
        let hidden = hiddenForFullscreen
        guard !NotchPanel.unseen else { return }
        panel.ignoresMouseEvents = hidden
        guard (panel.alphaValue < 0.5) != hidden else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HMotion.reduceMotion ? 0.01 : (hidden ? 0.2 : 0.14)
            panel.animator().alphaValue = hidden ? 0 : 1
        }
    }

    /// The display changed (connected, disconnected, rearranged).
    func refreshPlacement() {
        panel.setFrame(storedFrame(for: size), display: true)
        card.reposition()
        applyVisibility()
    }

    /// Right half of the screen anchors the object by its right edge, so it
    /// grows leftwards and never off screen.
    private var anchoredRight: Bool { prefs.floatX > 0.5 }

    private func storedFrame(for size: CGSize) -> CGRect {
        let v = visible
        let x = v.minX + Self.margin + CGFloat(prefs.floatX) * (v.width - size.width - Self.margin * 2)
        let y = v.maxY - Self.margin - size.height - CGFloat(prefs.floatY) * (v.height - size.height - Self.margin * 2)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    func start() {
        state.right = anchoredRight
        host.layoutSubtreeIfNeeded()
        let measured = host.intrinsicContentSize
        if measured.width > 1, measured.height > 1 { size = measured }
        panel.setFrame(storedFrame(for: size), display: true)
        panel.orderFrontRegardless()
        applyVisibility()
        card.deps.system.setDemand(.menuBar, for: "float")
        let timer = Timer(timeInterval: AnchorMotion.poll, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        removeClickMonitor()
        card.hide()
        panel.orderOut(nil)
        card.deps.system.setDemand(.idle, for: "float")
    }

    /// The anchored side and the top (or, near the bottom of the screen, the
    /// bottom) stay still while the object grows a message and folds it
    /// away. The window grows first and shrinks last, so the shape is never
    /// clipped while it moves, and the view is drawn against that corner.
    private func sizeChanged(_ newSize: CGSize) {
        guard newSize.width > 1, newSize.height > 1, !state.dragging else { return }
        // A shrink interrupted by dragging may leave a larger covering
        // window. Repair it afterwards, without restarting a pending shrink.
        guard newSize != size || (shrinkWork == nil && newSize != panel.frame.size) else { return }
        size = newSize
        shrinkWork?.cancel()
        shrinkWork = nil
        let old = panel.frame
        guard newSize != old.size else { return }
        shadow.follow()
        let cover = CGSize(width: max(old.width, newSize.width), height: max(old.height, newSize.height))
        let target = place(cover, from: old)
        if target != old { panel.setFrame(target, display: true) }
        card.reposition()
        guard cover != newSize else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.shrinkWork = nil
                guard !self.state.dragging else { return }
                let target = self.place(self.size, from: self.panel.frame)
                guard target != self.panel.frame else { return }
                self.panel.setFrame(target, display: true)
                self.shadow.follow(for: 0.05)
                self.card.reposition()
            }
        }
        shrinkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AnchorMotion.settle, execute: work)
    }

    private func place(_ size: CGSize, from old: CGRect) -> CGRect {
        let x = anchoredRight ? old.maxX - size.width : old.minX
        let y = state.growsUp ? old.minY : old.maxY - size.height
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    func expand(pinned: Bool = false) {
        insideSince = nil
        outsideSince = nil
        let anchor = panel.frame
        let right = anchoredRight
        let v = visible
        card.pinned = pinned
        let below = anchor.minY - 8 - card.contentSize.height >= v.minY + 6
        let alignment: Alignment = below ? (right ? .topTrailing : .topLeading)
                                         : (right ? .bottomTrailing : .bottomLeading)
        card.show(origin: right ? .topTrailing : .topLeading, alignment: alignment, showsTabs: true) { size in
            var x = right ? anchor.maxX - size.width : anchor.minX
            x = min(max(x, v.minX + 6), v.maxX - size.width - 6)
            let below = anchor.minY - 8 - size.height
            let y = below >= v.minY + 6 ? below : min(anchor.maxY + 8, v.maxY - size.height - 6)
            return CGRect(x: x, y: y, width: size.width, height: size.height)
        }
        if pinned { installClickMonitor() }
        applyVisibility()
    }

    func collapse() {
        removeClickMonitor()
        card.hide()
        applyVisibility()
    }

    func toggle() {
        card.isShown ? collapse() : expand(pinned: true)
    }

    private func tick() {
        guard !state.dragging, !hiddenForFullscreen else { return }
        let point = NSEvent.mouseLocation
        let now = Date()
        if !card.isShown {
            if panel.frame.insetBy(dx: -2, dy: -2).contains(point) {
                if let since = insideSince {
                    if now.timeIntervalSince(since) >= AnchorMotion.dwell + 0.04 { expand() }
                } else {
                    insideSince = now
                }
            } else {
                insideSince = nil
            }
        } else {
            let inside = panel.frame.insetBy(dx: -6, dy: -6).contains(point)
                || card.frame.insetBy(dx: -8, dy: -8).contains(point)
                || bridge.contains(point)
            if inside || card.pinned || card.isEditing {
                outsideSince = nil
            } else if let since = outsideSince {
                if now.timeIntervalSince(since) >= AnchorMotion.leave { collapse() }
            } else {
                outsideSince = now
            }
        }
    }

    /// The gap between the object and the card, so crossing it is not leaving.
    private var bridge: CGRect {
        panel.frame.union(card.frame).insetBy(dx: 30, dy: 0)
    }

    private func drag(ended: Bool) {
        let mouse = NSEvent.mouseLocation
        if !ended {
            if dragStart == nil {
                dragStart = (mouse, panel.frame.origin)
                state.dragging = true
                collapse()
            }
            guard let start = dragStart else { return }
            panel.setFrameOrigin(CGPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                         y: start.origin.y + mouse.y - start.mouse.y))
            return
        }
        dragStart = nil
        state.dragging = false
        // Dropped on another display: it lives there now.
        if let dropped = Displays.screen(containing: CGPoint(x: panel.frame.midX, y: panel.frame.midY)) {
            prefs.floatDisplay = Displays.id(of: dropped)
        }
        state.right = panel.frame.midX > visible.midX
        // Snap to the nearer side, like a picture-in-picture window, and
        // keep the height where it was dropped.
        let v = visible
        let frame = panel.frame
        let right = frame.midX > v.midX
        let usableW = max(1, v.width - frame.width - Self.margin * 2)
        let usableH = max(1, v.height - frame.height - Self.margin * 2)
        prefs.floatX = right ? 1 : 0
        let top = min(max(v.maxY - Self.margin - frame.maxY, 0), usableH)
        prefs.floatY = Double(top / usableH)
        _ = usableW
        let target = storedFrame(for: frame.size)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
            panel.animator().setFrame(target, display: true)
        }
        // A shrink can expire while a drag holds the covering window open.
        // Recover explicitly: changing dragging alone need not relayout SwiftUI.
        if shrinkWork == nil && panel.frame.size != size { sizeChanged(size) }
    }

    /// The pill or orb shows the message itself for a few seconds.
    func present(_ activity: LiveActivity, done: @escaping () -> Void) {
        guard !card.isShown, !state.dragging else { done(); return }
        // Grow away from the bottom of the screen: a message line or two is
        // about 32pt.
        state.growsUp = panel.frame.minY - 36 < visible.minY + 6
        withAnimation(AnchorMotion.morph) { state.alert = activity }
        applyVisibility()
        DispatchQueue.main.asyncAfter(deadline: .now() + activity.hold) { [weak self] in
            MainActor.assumeIsolated {
                withAnimation(AnchorMotion.morph) { self?.state.alert = nil }
                DispatchQueue.main.asyncAfter(deadline: .now() + AnchorMotion.settle) {
                    MainActor.assumeIsolated { self?.applyVisibility() }
                    done()
                }
            }
        }
    }

    private func installClickMonitor() {
        removeClickMonitor()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let point = NSEvent.mouseLocation
                if !self.panel.frame.contains(point) && !self.card.frame.contains(point) { self.collapse() }
            }
        }
    }

    private func removeClickMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }
}

struct FloatView: View {
    @ObservedObject var state: FloatState
    @ObservedObject var store: UsageStore
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var system: SystemMonitor
    var focus: FocusStore? = nil
    let onSize: (CGSize) -> Void
    let onDrag: (Bool) -> Void
    let onTap: () -> Void

    @ObservedObject private var settings = AppSettings.shared
    private var mode: UsageDisplayMode { settings.displayMode }

    private var corner: Alignment {
        switch (state.growsUp, state.right) {
        case (false, true): return .topTrailing
        case (false, false): return .topLeading
        case (true, true): return .bottomTrailing
        case (true, false): return .bottomLeading
        }
    }

    var body: some View {
        Group {
            if state.style == .pill { pill } else { orb }
        }
        .fixedSize()
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { _ in onDrag(false) }
            .onEnded { _ in onDrag(true) })
        .onTapGesture(perform: onTap)
        .animation(AnchorMotion.morph, value: state.alert?.id)
        // Drawn against the corner the window keeps still, so the window
        // catching up with a new size never moves the object.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
    }

    // MARK: Pill

    /// The pill stays as it is when something needs saying: the message
    /// arrives as a second line in the same glass.
    private var pill: some View {
        VStack(alignment: state.right ? .trailing : .leading, spacing: 0) {
            if state.growsUp, let a = state.alert { messageRow(a, divider: .bottom) }
            pillRow
                .frame(maxWidth: .infinity, alignment: state.right ? .trailing : .leading)
            if !state.growsUp, let a = state.alert { messageRow(a, divider: .top) }
        }
        .background(GlassBackground(radius: 15))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .help("Hotch · hover to open, drag to move")
    }

    private func messageRow(_ a: LiveActivity, divider edge: VerticalEdge) -> some View {
        message(a)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: edge == .top ? .top : .bottom) {
                Rectangle().fill(HP.track).frame(height: 0.5).padding(.horizontal, 11)
            }
            .transition(.opacity.combined(with: .offset(y: edge == .top ? -6 : 6)))
    }

    private var pillRow: some View {
        HStack(spacing: 9) {
            if let (usage, window) = tightest {
                let identity = ProviderIdentity.identity(for: usage.providerID)
                HStack(spacing: 5) {
                    BrandMark(kind: identity.mark, size: 12, tint: identity.accent)
                    Text(window.percent(mode).map { Fmt.percent($0) } ?? "—")
                        .foregroundStyle(window.isCritical ? HP.red : HP.text)
                }
                divider
            }
            HStack(spacing: 5) {
                Circle().fill(statusColor).frame(width: 6, height: 6)
                    .shadow(color: statusColor.opacity(0.8), radius: needsYou ? 3 : 0)
                Text(statusText).foregroundStyle(needsYou ? HP.amber : HP.text)
            }
            if let memory = system.latest?.memory, memory.totalBytes > 0 {
                divider
                HStack(spacing: 3) {
                    Text("Mem").foregroundStyle(HP.text3)
                    Text("\(SysFmt.percent(mode.meterPercent(memory.usedPercent)))%")
                        .foregroundStyle(memory.pressure == .critical ? HP.red : HP.text).monospacedDigit()
                }
            }
            if let focus {
                AnchorFocusReadout(focus: focus, style: .inline)
            }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .lineLimit(1)
        .padding(.horizontal, 11)
        .frame(height: 30)
    }

    private var divider: some View {
        Rectangle().fill(HP.track).frame(width: 1, height: 12)
    }

    // MARK: Orb

    /// The orb keeps its place on its side; a message stretches it into a
    /// capsule toward the middle of the screen, the ring still at the end.
    private var orb: some View {
        HStack(spacing: 0) {
            if !state.right { orbCore }
            if let focus {
                AnchorFocusReadout(focus: focus, style: .inline)
            }
            if let a = state.alert {
                message(a)
                    .padding(state.right ? .leading : .trailing, 18)
                    .padding(state.right ? .trailing : .leading, 4)
                    .transition(.opacity.combined(with: .offset(x: state.right ? 10 : -10)))
            }
            if state.right { orbCore }
        }
        .frame(height: 46)
        .background(GlassBackground(radius: 23))
        .clipShape(Capsule(style: .continuous))
        .overlay(alignment: state.right ? .topTrailing : .topLeading) {
            if needsYou || working > 0 {
                Circle().fill(statusColor).frame(width: 10, height: 10)
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1.5))
                    .shadow(color: statusColor.opacity(0.8), radius: 3)
                    .modifier(Pulse(on: working > 0 && !needsYou))
                    .offset(x: state.right ? 0 : 36)
            }
        }
        .contentShape(Capsule())
        .help("Hotch · hover to open, drag to move")
    }

    private var orbCore: some View {
        ZStack {
            if let (usage, window) = tightest {
                let identity = ProviderIdentity.identity(for: usage.providerID)
                ForecastRing(share: window.fillShare(mode), isCritical: window.isCritical,
                             color: identity.accent, size: 36, lineWidth: 3.4)
                BrandMark(kind: identity.mark, size: 14, tint: identity.accent)
            } else {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(HP.text2)
            }
        }
        .frame(width: 46, height: 46)
    }

    // MARK: Message

    private func message(_ a: LiveActivity) -> some View {
        HStack(spacing: 7) {
            switch a.icon {
            case .brand(let id):
                let identity = ProviderIdentity.identity(for: id)
                BrandMark(kind: identity.mark, size: 12, tint: identity.accent)
            case .symbol(let name):
                Image(systemName: name).font(.system(size: 11, weight: .semibold)).foregroundStyle(a.tint)
            }
            Text(a.leading).foregroundStyle(HP.text)
            if a.dot { Circle().fill(a.trailingTint).frame(width: 5, height: 5) }
            Text(a.trailing).foregroundStyle(a.trailingTint)
        }
        .font(.system(size: 11.5, weight: .semibold))
        .lineLimit(1)
        .fixedSize()
    }

    // MARK: Data

    private var tightest: (ProviderUsage, UsageWindow)? { tightestWindow(in: store) }

    private var needsYou: Bool { sessionStore.needsInputCount > 0 }
    private var working: Int { sessionStore.sessions.filter { $0.activity == .working || $0.activity == .shell }.count }

    private var statusColor: Color {
        if needsYou { return HP.amber }
        if working > 0 { return HP.ok }
        return HP.text3.opacity(0.6)
    }

    private var statusText: String {
        if needsYou { return sessionStore.needsInputCount == 1 ? "1 needs you" : "\(sessionStore.needsInputCount) need you" }
        if working > 0 { return "\(working) working" }
        return "idle"
    }
}

// MARK: - Keyboard shortcut

/// ⌥⌘H, registered with Carbon's hot key API: it needs no Accessibility
/// permission, unlike a global key monitor.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: () -> Void = {}

    func register(keyCode: UInt32 = UInt32(kVK_ANSI_H), modifiers: UInt32 = UInt32(cmdKey | optionKey)) {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let hotKey = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { hotKey.action() }
            }
            return noErr
        }, 1, &spec, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x4854_4348), id: 1)
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil
        handler = nil
    }
}

// MARK: - Choosing the anchor

/// Owns whichever anchor is in use and switches between them live.
@MainActor
final class AnchorManager {
    let card: CardPanelController
    private var rail: RailController?
    private var float: FloatController?
    private var notch: NotchWindowController?
    private var notchHover: HoverMonitor?
    private var outsideClickMonitor: Any?
    private let hotKey = HotKey()
    private var escMonitor: Any?
    private let fullscreen = FullscreenWatcher()
    /// With "Menu bar only", the shortcut opens the popover instead.
    var onMenuBarToggle: () -> Void = {}
    /// Native notch alerts use the original wing presenter owned by the app.
    var onNotchActivity: (LiveActivity) -> Void = { _ in }

    init(deps: CardDeps) {
        card = CardPanelController(deps: deps)
        hotKey.action = { [weak self] in self?.toggle() }
        fullscreen.onChange = { [weak self] in self?.applyFullscreen() }
        fullscreen.start()
        // Esc closes a card the shortcut opened.
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == UInt16(kVK_Escape) else { return event }
            var handled = false
            MainActor.assumeIsolated {
                guard let self, self.isShown else { return }
                self.dismiss()
                handled = true
            }
            return handled ? nil : event
        }
    }

    var current: HotchPrefs.Anchor = .menuBar

    func apply(_ anchor: HotchPrefs.Anchor) {
        rail?.stop()
        float?.stop()
        notchHover?.stop()
        notch?.stop()
        rail = nil
        float = nil
        notch = nil
        notchHover = nil
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        current = anchor
        switch anchor {
        case .notch:
            let deps = card.deps
            let n = NotchWindowController(store: deps.store, sessionStore: deps.sessionStore,
                                         clipboard: deps.clipboard, focus: deps.focus, model: PanelModel(),
                                         system: deps.system, backpack: deps.backpack)
            n.onOpenSettings = deps.openSettings
            n.actions.signInClaude = deps.signInClaude
            let hover = HoverMonitor()
            n.onExpandedChange = { [weak hover] expanded in hover?.noteExpanded(expanded) }
            hover.hotZones = { [weak n] in
                guard let n else { return nil }
                return (n.hoverZones, n.panelHoverZone)
            }
            hover.onExpand = { [weak n] point in n?.expand(near: point) }
            hover.onCollapse = { [weak n, weak hover] in
                n?.collapse()
                if n?.isExpanded == true { hover?.noteExpanded(true) }
            }
            notch = n
            notchHover = hover
            hover.start()
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let n = self.notch, n.isExpanded,
                          !n.panelHoverZone.contains(NSEvent.mouseLocation),
                          !n.hoverZones.contains(where: { $0.contains(NSEvent.mouseLocation) }) else { return }
                    self.dismiss()
                }
            }
        case .edge:
            let r = RailController(card: card)
            r.start()
            rail = r
        case .pill, .orb:
            let f = FloatController(card: card, style: anchor == .pill ? .pill : .orb)
            f.start()
            float = f
        case .menuBar:
            break
        }
        applyFullscreen()
    }

    /// Steps the anchor aside while an app is full screen on its display.
    private func applyFullscreen() {
        if let rail { rail.stepAside = fullscreen.isFullscreen(rail.screen) }
        if let float { float.stepAside = fullscreen.isFullscreen(float.screen) }
    }

    func applyShortcut(_ enabled: Bool) {
        enabled ? hotKey.register() : hotKey.unregister()
    }

    func refreshPlacement() {
        rail?.refreshPlacement()
        float?.refreshPlacement()
        if let notch {
            notch.invalidateHoverZones()
            let point = notch.geometry.map { CGPoint(x: $0.screenFrame.midX, y: $0.screenFrame.midY) }
            notch.updatePlacement(near: point)
        }
        applyFullscreen()
    }

    func toggle() {
        if let notch {
            if notch.isExpanded { dismiss() }
            else { notch.pinned = true; notch.expand(); notchHover?.noteExpanded(true) }
        } else if let rail { rail.toggle() } else if let float { float.toggle() } else { onMenuBarToggle() }
    }

    func dismiss() {
        rail?.collapse()
        float?.collapse()
        notch?.collapse(force: true)
        notchHover?.noteExpanded(false)
    }

    /// Brings forward the app a session runs in and puts the card away.
    func jump(to session: AgentSession) {
        SessionJump.go(to: session) { [weak self] success in
            if success { self?.dismiss() }
        }
    }

    /// A click on an alert acts on it: a session waiting or finished goes to
    /// its app; anything else opens the part of the card it is about.
    func act(on alert: LiveActivity) {
        let key = alert.key
        if key.hasPrefix("need-") || key.hasPrefix("done-"),
           let id = key.split(separator: "-", maxSplits: 1).last.map(String.init),
           let session = card.deps.sessionStore.sessions.first(where: { $0.id == id }) {
            jump(to: session)
            return
        }
        switch true {
        case key == "mem": open(.mac, detail: .memory)
        case key.hasPrefix("limit-"): open(.ai)
        case key == "thermal": open(.mac)
        case key == "focus": open(.desk)
        case key.hasPrefix("need-"), key.hasPrefix("done-"): open(.ai)
        default: open(.home)
        }
    }

    /// Opens the card on a section, pinned so it waits for the person.
    func open(_ page: PanelPage, detail: SystemDetailKind? = nil) {
        let pages = card.deps.pages
        pages.usageDetail = nil
        pages.page = page
        pages.backpackCard = false
        pages.macDetail = detail
        if let notch {
            notch.setPage(page)
            if let detail { notch.setDetail(detail) }
            notch.pinned = true
            notch.expand()
            notch.focusKeyboardIfPinned()
            notchHover?.noteExpanded(true)
        } else if let rail { rail.expand(pinned: true) } else if let float { float.expand(pinned: true) } else { onMenuBarToggle() }
    }

    func present(_ activity: LiveActivity, done: @escaping () -> Void) {
        if notch != nil {
            onNotchActivity(activity)
            done()
        } else if let rail { rail.present(activity, done: done) } else if let float { float.present(activity, done: done) } else { done() }
    }

    var isShown: Bool { card.isShown || notch?.isExpanded == true }
    func changePage(by delta: Int) {
        if let notch { notch.changePage(by: delta) } else { card.deps.pages.change(by: delta) }
    }
    /// Where the resting companion sits on screen, for welcome to point at.
    /// Nil with "Menu bar only". On a screen without a notch the hover strip
    /// is the whole menu bar, so a modest span at its centre stands in.
    var restingFrame: CGRect? {
        if let rail { return rail.restingFrame }
        if let float { return float.panel.frame }
        guard let notch, let geometry = notch.geometry ?? NotchGeometryResolver.geometries().first else { return nil }
        if geometry.isRealNotch { return geometry.notchRect }
        let width: CGFloat = 200
        return CGRect(x: geometry.notchRect.midX - width / 2, y: geometry.notchRect.minY,
                      width: width, height: geometry.notchRect.height)
    }
    var hasRealNotch: Bool { notch?.geometry?.isRealNotch ?? false }
    var cardWindow: NSWindow? { notch?.contentWindow ?? (card.isShown ? card.panel : nil) }
    var cardFrame: CGRect? { notch?.isExpanded == true ? notch?.panelFrame : (card.isShown ? card.frame : nil) }
}
