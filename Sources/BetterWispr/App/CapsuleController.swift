import AppKit
import BetterWisprCore
import Observation
import SwiftUI

private final class RecordingPanel: NSPanel {
    var acceptsLanguageNavigation = false
    override var canBecomeKey: Bool { acceptsLanguageNavigation }
    override var canBecomeMain: Bool { false }
}

@MainActor @Observable
final class CapsuleHover {
    enum Target: Hashable { case surface, microphone, notetaker, meetingNotes, dictation, translationLanguages }

    private(set) var isHovering = false
    private(set) var target: Target?
    @ObservationIgnored private var regions: [Target: CGRect] = [:]
    @ObservationIgnored private var location: CGPoint?

    /// Where the pill sat in the last layout, so a placement change can hold it still while the panel moves.
    var surface: CGRect? { regions[.surface] }

    func update(regions: [Target: CGRect]) {
        self.regions = regions
        move(to: location)
    }

    func move(to point: CGPoint?) {
        location = point
        guard let point, let surface = regions[.surface] else {
            set(isHovering: false, target: nil)
            return
        }
        // Keep the activation area stable while the small resting pill expands, whichever edge it rests on.
        let width = max(132, surface.width + 12)
        let height = max(48, surface.height + 16)
        let activation = CGRect(x: surface.midX - width / 2, y: surface.midY - height / 2,
                                width: width, height: height)
        let inside = activation.contains(point) || regions[.translationLanguages]?.contains(point) == true
        let hit = [Target.microphone, .notetaker, .meetingNotes, .dictation].first { regions[$0]?.contains(point) == true }
        // Crossing the narrow gap between controls must not flash the tooltip off.
        set(isHovering: inside, target: hit ?? (inside && target.flatMap { regions[$0] } != nil ? target : nil))
    }

    /// Writes only changes, since every pointer move on screen lands here.
    private func set(isHovering: Bool, target: Target?) {
        if self.isHovering != isHovering { self.isHovering = isHovering }
        if self.target != target { self.target = target }
    }
}

struct CapsuleRegions: PreferenceKey {
    static let defaultValue: [CapsuleHover.Target: CGRect] = [:]
    static func reduce(value: inout [CapsuleHover.Target: CGRect], nextValue: () -> [CapsuleHover.Target: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func capsuleRegion(_ target: CapsuleHover.Target) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: CapsuleRegions.self, value: [target: geometry.frame(in: .named("capsule"))])
            }
        }
    }
}

private final class CapsuleHostingView: NSHostingView<CapsuleView> {
    let hover: CapsuleHover

    init(model: AppModel, hover: CapsuleHover) {
        self.hover = hover
        super.init(rootView: CapsuleView(model: model, hover: hover))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @MainActor @preconcurrency required init(rootView: CapsuleView) { fatalError("init(rootView:) is unavailable") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); trackPointer() }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); trackPointer() }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); trackPointer() }

    func trackPointer() {
        guard let window else { return }
        let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        hover.move(to: CGPoint(x: point.x, y: isFlipped ? point.y : bounds.maxY - point.y))
    }
}

extension AppModel {
    /// The call the capsule offers the notetaker for; a dictation or a running notetaker hides the offer.
    var meetingPrompt: DetectedMeeting? {
        isBusy || meetings.capturingID != nil ? nil : meetingDetector.meeting
    }

    var showsCapsuleAtTop: Bool { meetingPrompt != nil && settings.meetingPromptPosition == .top }

    /// Hides the idle capsule and says where to turn it back on.
    func hideIdleCapsule() {
        settings.showCapsule = false
        saveSettings()
        ToastWindow.shared.show(Toast(title: L10n.tr("Capsule hidden"),
                                      message: L10n.tr("Turn on Floating recording capsule in Settings to bring it back."),
                                      systemImage: "eye.slash",
                                      action: Toast.Action(title: L10n.tr("Undo")) { [weak self] in
                                          self?.settings.showCapsule = true
                                          self?.saveSettings()
                                      }))
    }

    var showsCapsule: Bool {
        if isBusy && settings.hideCapsuleWhileDictating { return false }
        return settings.showCapsule || phase != .idle || !meetings.runs.isEmpty || meetings.message != nil || meetingDetector.meeting != nil
    }
}

@MainActor
final class CapsuleController: NSObject, NSWindowDelegate {
    private let panel: RecordingPanel
    private let model: AppModel
    private let hover = CapsuleHover()
    private let content: CapsuleHostingView
    private weak var previousKeyWindow: NSWindow?
    private var waitingToShowAfterKeyboardRelease = false
    private var pointerMonitors: [Any] = []
    private var glide: Task<Void, Never>?
    @ObservationIgnored private var fadeGeneration = 0
    /// The placement the panel currently reflects, so a change can glide instead of jumping.
    private var placementShown: CapsulePlacement?

    init(model: AppModel) {
        self.model = model
        content = CapsuleHostingView(model: model, hover: hover)
        panel = RecordingPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 240),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.delegate = self
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(focusChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(focusChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        observeMeetings()
        observeHover()
        pointerMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated { self?.content.trackPointer() }
            },
            NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                MainActor.assumeIsolated { self?.content.trackPointer() }
                return event
            }
        ].compactMap { $0 }
    }

    func update() {
        guard !waitingToShowAfterKeyboardRelease else { return }
        let needsKeyboard = model.showsCapsule && model.phase == .recording && model.showsTranslationLanguages
        if needsKeyboard, !panel.acceptsLanguageNavigation {
            previousKeyWindow = NSApp.isActive ? NSApp.keyWindow : nil
            panel.acceptsLanguageNavigation = true
            panel.makeKey()
        } else if !needsKeyboard, panel.acceptsLanguageNavigation {
            releaseLanguageKeyboard()
            return
        }
        if model.showsCapsule { show() } else { panel.orderOut(nil) }
    }

    private func releaseLanguageKeyboard() {
        waitingToShowAfterKeyboardRelease = true
        let restoreKeyWindow = panel.isKeyWindow && NSApp.isActive
        // Let AppKit order out the still-key panel before changing its eligibility.
        panel.orderOut(nil)
        panel.acceptsLanguageNavigation = false
        if restoreKeyWindow, previousKeyWindow?.isVisible == true { previousKeyWindow?.makeKey() }
        previousKeyWindow = nil
        // Leave the panel out of the window list until AppKit has handed back keyboard focus.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.waitingToShowAfterKeyboardRelease else { return }
            self.waitingToShowAfterKeyboardRelease = false
            self.update()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !waitingToShowAfterKeyboardRelease, panel.acceptsLanguageNavigation else { return }
        model.showsTranslationLanguages = false
    }

    private func observeMeetings() {
        withObservationTracking {
            _ = model.meetings.runs
            _ = model.meetings.message
            _ = model.meetingDetector.meeting
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.update()
                self?.observeMeetings()
            }
        }
    }

    /// Lets clicks outside the capsule's hover area reach the apps below the transparent panel.
    private func observeHover() {
        panel.ignoresMouseEvents = !hover.isHovering
        withObservationTracking {
            _ = hover.isHovering
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeHover() }
        }
    }

    /// The placement the panel shows: a meeting prompt at the top always rests centered below the menu bar.
    private var placement: CapsulePlacement {
        model.showsCapsuleAtTop ? .bottomCenter : model.settings.capsulePlacement
    }

    func show() {
        let placementChanged = placementShown != nil && placementShown != placement
        reposition(animated: placementChanged && panel.isVisible)
        content.trackPointer()
        panel.orderFrontRegardless()
    }

    @objc private func screensChanged() {
        reposition(animated: false)
    }

    @objc private func focusChanged() {
        reposition(animated: true)
    }

    /// Moves the panel onto the screen with focus; `animated` glides it there from where the pill is now.
    private func reposition(animated: Bool) {
        let previous = placementShown
        let holdsPill = animated && previous != placement
        // Read the pill's place on screen before the panel changes size, or the reading uses the new height.
        let resting = holdsPill ? pillOnScreen() : nil
        if panel.frame.size != placement.panelSize {
            panel.setFrame(NSRect(origin: panel.frame.origin, size: placement.panelSize), display: false)
            // Lay the new capsule out now, so the pill it will show is known before the panel moves.
            content.layoutSubtreeIfNeeded()
        }
        guard let origin = restingOrigin() else { return }
        placementShown = placement
        if let resting, let pill = laidOutPillSize() {
            holdPill(at: resting.center, size: pill)
        }
        glide(to: origin, animated: animated && panel.isVisible)
    }

    /// The panel origin on the screen showing the call, else the frontmost app's window, else the pointer.
    private func restingOrigin() -> CGPoint? {
        let screens = NSScreen.screens
        guard let screen = model.meetingPrompt.flatMap({ meeting in
            Self.screenIndex(showing: MeetingPlatform.windowBounds(of: meeting.appID), in: screens.map(\.frame)).map { screens[$0] }
        }) ?? Self.screenIndex(showing: Self.frontmostWindows(excluding: panel.windowNumber), in: screens.map(\.frame)).map({ screens[$0] })
            ?? screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        else { return nil }
        return Self.origin(atTop: model.showsCapsuleAtTop, placement: placement, size: panel.frame.size, frame: screen.frame,
                           visibleFrame: screen.visibleFrame, safeTop: screen.safeAreaInsets.top)
    }

    /// The pill's centre on screen and its size in the layout the panel shows right now.
    private func pillOnScreen() -> (center: CGPoint, size: CGSize)? {
        guard let surface = hover.surface else { return nil }
        return (CGPoint(x: panel.frame.minX + surface.midX, y: panel.frame.maxY - surface.midY), surface.size)
    }

    /// The pill the new layout draws, read after the resize has laid it out.
    private func laidOutPillSize() -> CGSize? { hover.surface?.size }

    /// Sets the panel origin so the pill keeps its place on screen while its content turns and re-anchors.
    private func holdPill(at center: CGPoint, size: CGSize) {
        panel.setFrameOrigin(Self.origin(holdingPillAt: center, size: size, placement: placement, panel: panel.frame.size))
    }

    /// The panel origin that keeps a pill of `size`, already laid out for `placement`, centred at `center`.
    static func origin(holdingPillAt center: CGPoint, size: CGSize, placement: CapsulePlacement, panel: CGSize) -> CGPoint {
        let offset = placement.pillOffset(for: size, in: panel)
        return CGPoint(x: center.x - offset.x - size.width / 2, y: center.y - offset.y - size.height / 2)
    }

    /// Glides the panel to `origin` on the spring the capsule content uses, from wherever it is now, and fades between opposite edges where a glide would streak across the whole screen.
    private func glide(to origin: CGPoint, animated: Bool) {
        glide?.cancel()
        glide = nil
        fadeGeneration += 1
        // A superseded fade may be mid-way to alpha 0; this move owns the panel now, so bring it back.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        guard animated, panel.frame.origin != origin, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.alphaValue = 1
            panel.setFrameOrigin(origin)
            return
        }
        let start = panel.frame.origin
        if hypot(origin.x - start.x, origin.y - start.y) > (panel.screen?.frame.width ?? 1440) * 0.6 {
            fade(to: origin)
            return
        }
        glide = Task { @MainActor [weak self] in
            // Two independent critically damped springs, matching `.spring(duration: 0.26, bounce: 0)` above.
            let step = 1.0 / 120
            let omega = 2 * Double.pi / 0.26
            var x = start.x, y = start.y
            var vx = 0.0, vy = 0.0
            while !Task.isCancelled {
                vx += ((origin.x - x) * omega * omega - 2 * omega * vx) * step
                vy += ((origin.y - y) * omega * omega - 2 * omega * vy) * step
                x += vx * step
                y += vy * step
                guard abs(origin.x - x) > 0.5 || abs(origin.y - y) > 0.5 || abs(vx) > 2 || abs(vy) > 2 else {
                    self?.panel.setFrameOrigin(origin)
                    return
                }
                guard let self else { return }
                self.panel.setFrameOrigin(CGPoint(x: x, y: y))
                guard (try? await Task.sleep(for: .seconds(step))) != nil else { return }
            }
        }
    }

    /// Fades the capsule out, moves it, and fades it in, for a move between opposite edges where gliding would streak.
    private func fade(to origin: CGPoint) {
        let half = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.1
        fadeGeneration += 1
        let generation = fadeGeneration
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = half
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // A later move owns the panel now; moving it here would put it back at this fade's target.
                guard let self, generation == self.fadeGeneration else { return }
                self.panel.setFrameOrigin(origin)
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = half
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.panel.animator().alphaValue = 1
                }
            }
        })
    }

    /// The panel origin for `placement` along the bottom of the visible frame or centered on a side edge, or centered just below the menu bar and camera housing.
    static func origin(atTop: Bool, placement: CapsulePlacement = .bottomCenter, size: CGSize, frame: CGRect, visibleFrame: CGRect, safeTop: CGFloat) -> CGPoint {
        guard atTop else {
            return CGPoint(x: placement.restingX(in: visibleFrame, width: size.width),
                           y: placement.restingY(in: visibleFrame, height: size.height))
        }
        return CGPoint(x: frame.midX - size.width / 2, y: min(visibleFrame.maxY, frame.maxY - safeTop) - size.height - 4)
    }

    /// The frontmost app's on-screen windows in front-to-back order, so the capsule follows the window in use even when the pointer never moved.
    static func frontmostWindows(excluding windowNumber: Int) -> [CGRect] {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return windows.compactMap { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowNumber as String] as? Int != windowNumber,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }

    /// The screen, by index into `screens` (the first is the primary display), holding most of the frontmost sizable window in Quartz `windows`.
    static func screenIndex(showing windows: [CGRect], in screens: [CGRect]) -> Int? {
        guard let primary = screens.first,
              let window = windows.first(where: { $0.width >= 200 && $0.height >= 150 }) else { return nil }
        let flipped = CGRect(x: window.minX, y: primary.maxY - window.maxY, width: window.width, height: window.height)
        let overlaps = screens.map { $0.intersection(flipped) }.map { $0.isNull ? 0 : $0.width * $0.height }
        guard let best = overlaps.indices.max(by: { overlaps[$0] < overlaps[$1] }), overlaps[best] > 0 else { return nil }
        return best
    }

    func close() {
        waitingToShowAfterKeyboardRelease = false
        panel.delegate = nil
        pointerMonitors.forEach(NSEvent.removeMonitor)
        pointerMonitors = []
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        panel.close()
    }
}

extension CapsulePlacement {
    var title: String {
        switch self {
        case .bottomCenter: L10n.tr("Bottom center")
        case .bottomLeft: L10n.tr("Bottom left")
        case .bottomRight: L10n.tr("Bottom right")
        case .leftEdge: L10n.tr("Left edge")
        case .rightEdge: L10n.tr("Right edge")
        }
    }

    /// Where the pill sits inside the preview of a screen in Settings, and within the panel itself.
    var alignment: Alignment {
        switch self {
        case .bottomCenter: .bottom
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        case .leftEdge: .leading
        case .rightEdge: .trailing
        }
    }

    /// A side placement centers its stack, since the capsule's own horizontal axis becomes the screen's vertical one.
    var stackAlignment: HorizontalAlignment {
        switch self {
        case .bottomCenter, .leftEdge, .rightEdge: .center
        case .bottomLeft: .leading
        case .bottomRight: .trailing
        }
    }

    /// Where a card grows from when it swaps in, so it never detaches from the edge the pill rests against.
    var transitionAnchor: UnitPoint {
        switch self {
        case .bottomCenter, .bottomLeft, .bottomRight: .bottom
        case .leftEdge: .leading
        case .rightEdge: .trailing
        }
    }

    /// The capsule's own layout size, before a side placement turns it.
    static let capsuleWidth: CGFloat = 440
    static let capsuleHeight: CGFloat = 240

    /// A side capsule is a tall column: wide enough for its labels, with room beside it for a preview.
    var panelSize: CGSize {
        restsAtBottom ? CGSize(width: Self.capsuleWidth, height: Self.capsuleHeight)
                      : CGSize(width: 320, height: 460)
    }

    /// Padding in panel space: side edges keep the pill the same 16 points off the screen edge.
    var contentInsets: EdgeInsets {
        switch self {
        case .bottomCenter, .bottomLeft, .bottomRight: EdgeInsets(top: 0, leading: 12, bottom: 16, trailing: 12)
        case .leftEdge: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 12)
        case .rightEdge: EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 16)
        }
    }

    /// The panel origin's x: centered or at a margin along the bottom, flush with a side edge.
    func restingX(in visibleFrame: CGRect, width: CGFloat) -> CGFloat {
        switch self {
        case .bottomCenter: visibleFrame.midX - width / 2
        case .bottomLeft: visibleFrame.minX + 16
        case .bottomRight: visibleFrame.maxX - width - 16
        case .leftEdge: visibleFrame.minX
        case .rightEdge: visibleFrame.maxX - width
        }
    }

    /// The panel origin's y: just above the Dock along the bottom, centered on the screen on a side edge.
    func restingY(in visibleFrame: CGRect, height: CGFloat) -> CGFloat {
        switch self {
        case .bottomCenter, .bottomLeft, .bottomRight: visibleFrame.minY + 12
        case .leftEdge, .rightEdge: visibleFrame.midY - height / 2
        }
    }

    /// Where a pill of `pill` size rests inside a panel of `panel` size, used to hold it still while the layout changes.
    func pillOffset(for pill: CGSize, in panel: CGSize) -> CGPoint {
        let insets = contentInsets
        let x: CGFloat = if alignment == .leading || alignment == .bottomLeading {
            insets.leading
        } else if alignment == .trailing || alignment == .bottomTrailing {
            panel.width - insets.trailing - pill.width
        } else {
            (panel.width - pill.width) / 2
        }
        return CGPoint(x: x, y: restsAtBottom ? insets.bottom : (panel.height - pill.height) / 2)
    }
}
