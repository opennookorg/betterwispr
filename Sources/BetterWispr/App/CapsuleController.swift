import AppKit
import BetterWisprCore
import Observation
import SwiftUI

final class RecordingPanel: NSPanel {
    /// Where the pointer is on screen; replaced in tests.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    var acceptsLanguageNavigation = false
    /// Whether a press here may turn into a drag of the capsule.
    var canDrag: (NSPoint) -> Bool = { _ in false }
    var onDrag: () -> Void = {}
    /// Called each time a drag moves the panel.
    var onMove: () -> Void = {}
    var onDrop: () -> Void = {}
    /// The press in progress: the pointer and the panel origin where it began, both on screen.
    private var press: (pointer: NSPoint, origin: NSPoint)?
    private var isDragging = false

    /// Turns a press that travels into a move of the panel, leaving a press that stays put as a click.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            press = canDrag(event.locationInWindow) ? (pointer(), frame.origin) : nil
            isDragging = false
        case .leftMouseDragged:
            guard let press else { break }
            let pointer = pointer()
            let dx = pointer.x - press.pointer.x, dy = pointer.y - press.pointer.y
            if !isDragging {
                guard hypot(dx, dy) > 4 else { break }
                isDragging = true
                onDrag()
                cancelClick(event)
            }
            setFrameOrigin(NSPoint(x: press.origin.x + dx, y: press.origin.y + dy))
            onMove()
            return
        case .leftMouseUp:
            press = nil
            if isDragging {
                isDragging = false
                onDrop()
                return
            }
        default: break
        }
        super.sendEvent(event)
    }

    /// Releases the pressed control far outside itself, so dragging from a button never clicks it.
    private func cancelClick(_ event: NSEvent) {
        guard let release = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000),
                                               modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                               windowNumber: windowNumber, context: nil,
                                               eventNumber: event.eventNumber, clickCount: 1, pressure: 0) else { return }
        super.sendEvent(release)
    }
    override var canBecomeKey: Bool { acceptsLanguageNavigation }
    override var canBecomeMain: Bool { false }
}

@MainActor @Observable
final class CapsuleHover {
    enum Target: Hashable { case surface, microphone, notetaker, meetingNotes, dictation, translationLanguages }

    private(set) var isHovering = false
    private(set) var target: Target?
    /// How long the pointer must stay on the resting pill before it opens, so passing over it does nothing.
    @ObservationIgnored private let dwell: Duration
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var regions: [Target: CGRect] = [:]
    @ObservationIgnored private var location: CGPoint?

    init(dwell: Duration = .zero) {
        self.dwell = dwell
    }

    /// Where the pill sat in the last layout, so a placement change can hold it still while the panel moves.
    var surface: CGRect? { regions[.surface] }

    func update(regions: [Target: CGRect]) {
        self.regions = regions
        move(to: location)
    }

    func move(to point: CGPoint?) {
        location = point
        guard let point, let surface = regions[.surface] else {
            stopOpening()
            set(isHovering: false, target: nil)
            return
        }
        // Only a pointer close to the pill opens it. Once open, the area stays stable while the small pill expands,
        // whichever edge it rests on.
        let width = isHovering ? max(132, surface.width + 12) : surface.width + 28
        let height = isHovering ? max(48, surface.height + 16) : surface.height + 24
        let activation = CGRect(x: surface.midX - width / 2, y: surface.midY - height / 2,
                                width: width, height: height)
        let inside = activation.contains(point) || regions[.translationLanguages]?.contains(point) == true
        let hit = [Target.microphone, .notetaker, .meetingNotes, .dictation].first { regions[$0]?.contains(point) == true }
        if !inside { stopOpening() }
        // Cards and the dictation pill have buttons already on screen, so only the resting pill waits.
        let isResting = max(surface.width, surface.height) <= 40
        if inside, !isHovering, isResting, dwell > .zero {
            openAfterDwell()
            return
        }
        // Crossing the narrow gap between controls must not flash the tooltip off.
        set(isHovering: inside, target: hit ?? (inside && target.flatMap { regions[$0] } != nil ? target : nil))
    }

    private func openAfterDwell() {
        guard opening == nil else { return }
        opening = Task { [weak self, dwell] in
            guard (try? await Task.sleep(for: dwell)) != nil, let self else { return }
            self.opening = nil
            // The pointer is still on the pill, or leaving would have cancelled this.
            self.set(isHovering: true, target: nil)
            self.move(to: self.location)
        }
    }

    private func stopOpening() {
        opening?.cancel()
        opening = nil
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
    /// Set while the capsule is dragged, when pointer moves must not close it.
    var holdsHover = false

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
        guard !holdsHover, let window else { return }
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
    private let hover = CapsuleHover(dwell: .milliseconds(200))
    private let dropZones = CapsuleDropZones()
    private var isDragging = false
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
        panel.canDrag = { [weak self] in self?.canDrag(from: $0) ?? false }
        panel.onDrag = { [weak self] in self?.beginDrag() }
        panel.onMove = { [weak self] in self?.showDropZones() }
        panel.onDrop = { [weak self] in self?.endDrag() }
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
        panel.ignoresMouseEvents = !hover.isHovering && !isDragging
        withObservationTracking {
            _ = hover.isHovering
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeHover() }
        }
    }

    /// Whether a press at `point`, in window coordinates, landed on the capsule where it may be moved.
    private func canDrag(from point: NSPoint) -> Bool {
        guard !model.showsCapsuleAtTop, let surface = hover.surface else { return false }
        return surface.contains(CGPoint(x: point.x, y: content.bounds.height - point.y))
    }

    private func beginDrag() {
        isDragging = true
        glide?.cancel()
        glide = nil
        fadeGeneration += 1
        panel.alphaValue = 1
        // The pill stays open while it travels, so it does not shrink to a sliver mid-drag.
        content.holdsHover = true
        showDropZones()
    }

    /// The screen under the pointer, where a drop would land.
    private func screenUnderPointer() -> NSScreen? {
        NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? panel.screen
    }

    private func showDropZones() {
        guard let screen = screenUnderPointer() else { return }
        dropZones.show(on: screen, pointer: NSEvent.mouseLocation, below: panel.windowNumber)
    }

    /// Snaps to the resting place nearest where the capsule was let go, and remembers it.
    private func endDrag() {
        isDragging = false
        dropZones.hide()
        content.holdsHover = false
        let pointer = NSEvent.mouseLocation
        if let screen = screenUnderPointer() {
            let placement = CapsulePlacement.nearest(to: pointer, in: screen.visibleFrame)
            if placement != model.settings.capsulePlacement {
                model.settings.capsulePlacement = placement
                model.saveSettings()
            }
        }
        reposition(animated: true)
        observeHover()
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
        // The pointer owns the panel until the capsule is dropped.
        guard !isDragging else { return }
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

    /// The panel origin for `placement` along the bottom of the visible frame or centered on a side edge, or just below the menu bar and camera housing.
    static func origin(atTop: Bool, placement: CapsulePlacement = .bottomCenter, size: CGSize, frame: CGRect, visibleFrame: CGRect, safeTop: CGFloat) -> CGPoint {
        let top = min(visibleFrame.maxY, frame.maxY - safeTop) - size.height - 4
        guard atTop else {
            return CGPoint(x: placement.restingX(in: visibleFrame, width: size.width),
                           y: placement.restsAtTop ? top : placement.restingY(in: visibleFrame, height: size.height))
        }
        return CGPoint(x: frame.midX - size.width / 2, y: top)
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
        dropZones.hide()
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
        case .topCenter: L10n.tr("Top center")
        case .topLeft: L10n.tr("Top left")
        case .topRight: L10n.tr("Top right")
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
        case .topCenter: .top
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        }
    }

    /// A side placement centers its stack, since the capsule's own horizontal axis becomes the screen's vertical one.
    var stackAlignment: HorizontalAlignment {
        switch self {
        case .bottomCenter, .topCenter, .leftEdge, .rightEdge: .center
        case .bottomLeft, .topLeft: .leading
        case .bottomRight, .topRight: .trailing
        }
    }

    /// Where a card grows from when it swaps in, so it never detaches from the edge the pill rests against.
    var transitionAnchor: UnitPoint {
        switch self {
        case .bottomCenter, .bottomLeft, .bottomRight: .bottom
        case .topCenter, .topLeft, .topRight: .top
        case .leftEdge: .leading
        case .rightEdge: .trailing
        }
    }

    /// The capsule's own layout size, before a side placement turns it.
    static let capsuleWidth: CGFloat = 440
    static let capsuleHeight: CGFloat = 240

    /// A side capsule is a tall column: wide enough for its labels, with room beside it for a preview.
    var panelSize: CGSize {
        restsOnSide ? CGSize(width: 320, height: 460)
                    : CGSize(width: Self.capsuleWidth, height: Self.capsuleHeight)
    }

    /// Padding in panel space: side edges keep the pill the same 16 points off the screen edge.
    var contentInsets: EdgeInsets {
        switch self {
        case .bottomCenter, .bottomLeft, .bottomRight: EdgeInsets(top: 0, leading: 12, bottom: 16, trailing: 12)
        case .leftEdge: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 12)
        case .rightEdge: EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 16)
        case .topCenter, .topLeft, .topRight: EdgeInsets(top: 8, leading: 12, bottom: 0, trailing: 12)
        }
    }

    /// The panel origin's x: centered or at a margin along the bottom, flush with a side edge.
    func restingX(in visibleFrame: CGRect, width: CGFloat) -> CGFloat {
        switch self {
        case .bottomCenter, .topCenter: visibleFrame.midX - width / 2
        case .bottomLeft, .topLeft: visibleFrame.minX + 16
        case .bottomRight, .topRight: visibleFrame.maxX - width - 16
        case .leftEdge: visibleFrame.minX
        case .rightEdge: visibleFrame.maxX - width
        }
    }

    /// The panel origin's y: just above the Dock along the bottom, centered on the screen on a side edge.
    func restingY(in visibleFrame: CGRect, height: CGFloat) -> CGFloat {
        switch self {
        case .bottomCenter, .bottomLeft, .bottomRight: visibleFrame.minY + 12
        case .leftEdge, .rightEdge: visibleFrame.midY - height / 2
        case .topCenter, .topLeft, .topRight: visibleFrame.maxY - height - 4
        }
    }

    /// Where a pill of `pill` size rests inside a panel of `panel` size, used to hold it still while the layout changes.
    func pillOffset(for pill: CGSize, in panel: CGSize) -> CGPoint {
        let insets = contentInsets
        let x: CGFloat = if alignment == .leading || alignment == .bottomLeading || alignment == .topLeading {
            insets.leading
        } else if alignment == .trailing || alignment == .bottomTrailing || alignment == .topTrailing {
            panel.width - insets.trailing - pill.width
        } else {
            (panel.width - pill.width) / 2
        }
        let y: CGFloat = if restsOnSide {
            (panel.height - pill.height) / 2
        } else if restsAtTop {
            panel.height - insets.top - pill.height
        } else {
            insets.bottom
        }
        return CGPoint(x: x, y: y)
    }

    /// The placement whose resting point on `visibleFrame` is closest to where the capsule was dropped.
    static func nearest(to point: CGPoint, in visibleFrame: CGRect) -> CapsulePlacement {
        func distance(_ placement: CapsulePlacement) -> CGFloat {
            let x: CGFloat = switch placement {
            case .bottomLeft, .topLeft, .leftEdge: visibleFrame.minX
            case .bottomCenter, .topCenter: visibleFrame.midX
            case .bottomRight, .topRight, .rightEdge: visibleFrame.maxX
            }
            let y: CGFloat = if placement.restsOnSide {
                visibleFrame.midY
            } else if placement.restsAtTop {
                visibleFrame.maxY
            } else {
                visibleFrame.minY
            }
            return hypot(point.x - x, point.y - y)
        }
        return allCases.min { distance($0) < distance($1) } ?? .bottomCenter
    }
}
