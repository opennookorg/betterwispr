import AppKit
import ApplicationServices
import Carbon.HIToolbox

public enum OutputResult: Sendable, Equatable {
    case copied
    case copiedForManualPaste
    case pasted(into: String)
}

@MainActor
public protocol TextOutputIntegration {
    func deliver(_ text: String, to target: NSRunningApplication?) async throws -> OutputResult
}

@MainActor
public struct ClipboardIntegration: TextOutputIntegration {
    public init() {}
    public func deliver(_ text: String, to target: NSRunningApplication?) async throws -> OutputResult {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else { throw OutputError.clipboard }
        return .copied
    }
}

@MainActor
public struct FocusedAppIntegration: TextOutputIntegration {
    private static var pendingRestore: (contents: (items: [NSPasteboardItem], changeCount: Int), task: Task<Void, Never>)?
    private static let screenSharing = "com.apple.ScreenSharing"
    public let keepsCopy: Bool
    private let expectedFocus: AXUIElement?
    private let expectedWindow: AXUIElement?
    public let returnsToTarget: Bool

    public init(keepsCopy: Bool, expectedFocus: AXUIElement? = nil, expectedWindow: AXUIElement? = nil, returnsToTarget: Bool = false) {
        self.keepsCopy = keepsCopy
        self.expectedFocus = expectedFocus
        self.expectedWindow = expectedWindow
        self.returnsToTarget = returnsToTarget
    }

    public func deliver(_ text: String, to target: NSRunningApplication?) async throws -> OutputResult {
        try Task.checkCancellation()
        guard let target, !target.isTerminated,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              AXIsProcessTrusted() else {
            _ = try await ClipboardIntegration().deliver(text, to: nil)
            return .copiedForManualPaste
        }
        if !isDestinationReady(for: target) {
            guard returnsToTarget, Self.hasRecordedDestination(expectedFocus: expectedFocus, expectedWindow: expectedWindow),
                  windowIsOpen(in: target), shouldRestoreFocus(for: target) else {
                _ = try await ClipboardIntegration().deliver(text, to: nil)
                return .copiedForManualPaste
            }
            let restored = await Self.waitForDestination(
                activate: { Self.bringToFront(target, window: expectedWindow) },
                isReady: { isDestinationReady(for: target) },
                isAlive: { !target.isTerminated }
            )
            try Task.checkCancellation()
            guard restored else {
                _ = try await ClipboardIntegration().deliver(text, to: nil)
                return .copiedForManualPaste
            }
        }
        let pasteboard = NSPasteboard.general
        let previousItems = Self.clipboardItems(pasteboard, pending: Self.pendingRestore?.contents)
        Self.pendingRestore?.task.cancel()
        Self.pendingRestore = nil
        _ = try await ClipboardIntegration().deliver(text, to: target)
        let ourChange = pasteboard.changeCount
        let isScreenSharing = target.bundleIdentifier == Self.screenSharing
        if isScreenSharing, !(await Self.sendClipboard(through: target, while: {
            !Task.isCancelled && pasteboard.changeCount == ourChange && isDestinationReady(for: target)
        })) { return .copiedForManualPaste }
        try Task.checkCancellation()
        guard pasteboard.changeCount == ourChange,
              isDestinationReady(for: target),
              let events = Self.pasteKeystroke() else { return .copiedForManualPaste }
        for event in events { event.postToPid(target.processIdentifier) }
        if !keepsCopy, !isScreenSharing {
            Self.pendingRestore = ((previousItems, ourChange), Task {
                // ponytail: applications expose no paste acknowledgement; allow 750 ms before restoring.
                try? await Task.sleep(for: .milliseconds(750))
                guard !Task.isCancelled else { return }
                Self.pendingRestore = nil
                if pasteboard.changeCount == ourChange {
                    pasteboard.clearContents()
                    if !previousItems.isEmpty { _ = pasteboard.writeObjects(previousItems) }
                }
            })
        }
        return .pasted(into: target.localizedName ?? L10n.tr("your app"))
    }

    /// Posts `keystroke` to `target` only while it is still the frontmost app with the field the dictation started in.
    public func press(_ keystroke: SendKeystroke, in target: NSRunningApplication, requiringRecordedFocus: Bool) -> Bool {
        guard !Task.isCancelled, !target.isTerminated, AXIsProcessTrusted(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier,
              Self.sendFocusMatches(expectedFocus, current: Self.focusedElement(in: target), requiringRecorded: requiringRecordedFocus),
              Self.sendWindowMatches(expectedFocus: expectedFocus, expectedWindow: expectedWindow, currentWindow: Self.focusedWindow(in: target)),
              let events = Self.keystrokeEvents(for: keystroke) else { return false }
        for event in events { event.postToPid(target.processIdentifier) }
        return true
    }

    static let leftCommandDeviceFlag = CGEventFlags(rawValue: 0x8)

    /// The device-dependent bits a real keyboard sets alongside each modifier mask, for the left-hand key.
    static let modifierKeys: [(modifier: ShortcutModifiers, virtualKey: CGKeyCode, flags: CGEventFlags)] = [
        (.control, CGKeyCode(kVK_Control), [.maskControl, CGEventFlags(rawValue: 0x1)]),
        (.option, CGKeyCode(kVK_Option), [.maskAlternate, CGEventFlags(rawValue: 0x20)]),
        (.shift, CGKeyCode(kVK_Shift), [.maskShift, CGEventFlags(rawValue: 0x2)]),
        (.command, CGKeyCode(kVK_Command), [.maskCommand, leftCommandDeviceFlag]),
    ]

    /// A keystroke as a physical keyboard sends it: each modifier pressed as its own flags-changed event, the key, then the
    /// modifiers released. Every event carries explicit flags, so modifiers still held from the dictation shortcut can't
    /// turn a bare Return into Option- or Shift-Return. For ⌘V this produces exactly `pasteKeystroke`.
    static func keystrokeEvents(for keystroke: SendKeystroke) -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return nil }
        let held = modifierKeys.filter { keystroke.modifiers.contains($0.modifier) }
        var flags: CGEventFlags = []
        var events: [CGEvent] = []
        for modifier in held {
            flags.formUnion(modifier.flags)
            guard let press = CGEvent(keyboardEventSource: source, virtualKey: modifier.virtualKey, keyDown: true) else { return nil }
            press.type = .flagsChanged
            press.flags = flags
            events.append(press)
        }
        guard let keyCode = CGKeyCode(exactly: keystroke.keyCode),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return nil }
        down.flags = flags
        up.flags = flags
        events += [down, up]
        for modifier in held.reversed() {
            flags.subtract(modifier.flags)
            guard let release = CGEvent(keyboardEventSource: source, virtualKey: modifier.virtualKey, keyDown: false) else { return nil }
            release.type = .flagsChanged
            release.flags = flags
            events.append(release)
        }
        return events
    }

    /// Presses Screen Sharing's Send Clipboard, turning Use Shared Clipboard off around it because that setting disables the item.
    static func sendClipboard(through app: NSRunningApplication, while isCurrent: () -> Bool) async -> Bool {
        guard let send = menuItem(sendClipboardKey, of: app) else { return false }
        if send.bool(kAXEnabledAttribute) == true { return isCurrent() && press(send) }
        guard let shared = menuItem(sharedClipboardKey, of: app), shared.bool(kAXEnabledAttribute) == true,
              !(shared.string(kAXMenuItemMarkCharAttribute) ?? "").isEmpty, press(shared) else { return false }
        let sent = await becomesEnabled(send) && isCurrent() && press(send)
        if (shared.string(kAXMenuItemMarkCharAttribute) ?? "").isEmpty { _ = press(shared) }
        return sent
    }

    static let sendClipboardKey = "281.title"
    static let sharedClipboardKey = "100521.title"

    /// A menu item's title in every language the app ships, from its `MainMenu.loctable`.
    static func menuTitles(_ key: String, in bundle: URL?) -> Set<String> {
        guard let url = bundle?.appendingPathComponent("Contents/Resources/MainMenu.loctable"),
              let tables = NSDictionary(contentsOf: url) as? [String: Any] else { return [] }
        return Set(tables.values.compactMap { ($0 as? [String: Any])?[key] as? String })
    }

    private static func menuItem(_ key: String, of app: NSRunningApplication) -> AXUIElement? {
        let titles = menuTitles(key, in: app.bundleURL)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        let menus = root.element(kAXMenuBarAttribute)?.elements(kAXChildrenAttribute).flatMap { $0.elements(kAXChildrenAttribute) } ?? []
        return menus.lazy.flatMap { $0.elements(kAXChildrenAttribute) }.first { titles.contains($0.string(kAXTitleAttribute) ?? "") }
    }

    private static func press(_ item: AXUIElement) -> Bool { AXUIElementPerformAction(item, kAXPressAction as CFString) == .success }

    /// Waits for AppKit, which refreshes menu state for Accessibility about once a second and ignores presses on stale disabled items.
    private static func becomesEnabled(_ item: AXUIElement) async -> Bool {
        for _ in 0..<40 where !Task.isCancelled {
            if item.bool(kAXEnabledAttribute) == true { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// Command-V as a physical keyboard sends it, with left Command pressed and released as its own events.
    static func pasteKeystroke(vKey: CGKeyCode = commandKeyCode(typing: "v", fallback: CGKeyCode(kVK_ANSI_V))) -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let commandDown = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: true),
              let vDown = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
              let vUp = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false),
              let commandUp = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: false) else { return nil }
        commandDown.type = .flagsChanged
        commandUp.type = .flagsChanged
        let leftCommand: CGEventFlags = [.maskCommand, leftCommandDeviceFlag]
        commandDown.flags = leftCommand
        vDown.flags = leftCommand
        vUp.flags = leftCommand
        commandUp.flags = []
        return [commandDown, vDown, vUp, commandUp]
    }

    /// The key that types `character` with Command held in the current layout, so Dvorak and "QWERTY ⌘" layouts paste.
    static func commandKeyCode(typing character: String, fallback: CGKeyCode) -> CGKeyCode {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(layout).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let keyboard = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return fallback }
            return keyCode(typing: character) { commandCharacter(of: $0, in: keyboard) } ?? fallback
        }
    }

    /// The first virtual key code whose translated character is `character`.
    nonisolated static func keyCode(typing character: String, translate: (CGKeyCode) -> String?) -> CGKeyCode? {
        (0..<CGKeyCode(128)).first { translate($0) == character }
    }

    private static func commandCharacter(of keyCode: CGKeyCode, in keyboard: UnsafePointer<UCKeyboardLayout>) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(keyboard, keyCode, UInt16(kUCKeyActionDown), UInt32((cmdKey >> 8) & 0xFF), UInt32(LMGetKbdType()),
                                    OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &deadKeyState, characters.count, &length, &characters)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }

    public static func focusedElement(in app: NSRunningApplication?) -> AXUIElement? {
        guard let app, AXIsProcessTrusted(), app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.1)
        return element.element(kAXFocusedUIElementAttribute)
    }

    /// Captures the window where dictation started: the focused element's own window, or the app's focused standard window when no field was exposed.
    public static func targetWindow(for app: NSRunningApplication?, focusedElement: AXUIElement? = nil) -> AXUIElement? {
        guard let app, AXIsProcessTrusted(), app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        if let focusedElement {
            AXUIElementSetMessagingTimeout(focusedElement, 0.1)
            if let window = focusedElement.element(kAXWindowAttribute) { return window }
        }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.1)
        guard let window = application.element(kAXFocusedWindowAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.1)
        return window.string(kAXSubroleAttribute) == kAXStandardWindowSubrole ? window : nil
    }

    static func focusedWindow(in app: NSRunningApplication?) -> AXUIElement? {
        guard let app, AXIsProcessTrusted(), app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.1)
        return application.element(kAXFocusedWindowAttribute)
    }

    static func focusMatches(_ expected: AXUIElement?, current: AXUIElement?) -> Bool {
        guard let expected else { return true }
        return current.map { CFEqual(expected, $0) } ?? false
    }

    static func windowMatches(_ expected: AXUIElement?, current: AXUIElement?) -> Bool {
        guard let expected else { return true }
        return current.map { CFEqual(expected, $0) } ?? false
    }

    /// Whether the destination app, window and field match where the dictation began.
    static func destinationMatches(isFrontmost: Bool, expectedFocus: AXUIElement?, currentFocus: AXUIElement?,
                                   expectedWindow: AXUIElement?, currentWindow: AXUIElement?) -> Bool {
        guard isFrontmost else { return false }
        if expectedFocus != nil {
            guard focusMatches(expectedFocus, current: currentFocus) else { return false }
            return currentWindow == nil || windowMatches(expectedWindow, current: currentWindow)
        }
        return windowMatches(expectedWindow, current: currentWindow)
    }

    /// Whether dictation recorded a field or a window whose focus can be confirmed after raising the app; with neither, a raised app would paste into whatever it focuses.
    static func hasRecordedDestination(expectedFocus: AXUIElement?, expectedWindow: AXUIElement?) -> Bool {
        expectedFocus != nil || expectedWindow != nil
    }

    /// Whether the recorded window is still one of the app's windows, so a closed starting window falls back to copying instead of raising another window.
    private func windowIsOpen(in target: NSRunningApplication) -> Bool {
        guard let expectedWindow else { return true }
        return Self.windowIsOpen(expectedWindow, in: target)
    }

    static func windowIsOpen(_ window: AXUIElement, in app: NSRunningApplication) -> Bool {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.1)
        return application.elements(kAXWindowsAttribute).contains { CFEqual(window, $0) }
    }

    /// Restoration can only help when another app is frontmost or another window of the same app is focused; moving to a different field or tab inside the same window fails fast.
    static func shouldRestoreFocus(isFrontmost: Bool, expectedWindow: AXUIElement?, currentWindow: AXUIElement?) -> Bool {
        if !isFrontmost { return true }
        guard let expectedWindow else { return false }
        return !windowMatches(expectedWindow, current: currentWindow)
    }

    private func isDestinationReady(for target: NSRunningApplication) -> Bool {
        let isFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
        guard isFrontmost else { return false }
        return Self.destinationMatches(
            isFrontmost: true,
            expectedFocus: expectedFocus,
            currentFocus: expectedFocus == nil ? nil : Self.focusedElement(in: target),
            expectedWindow: expectedWindow,
            currentWindow: expectedWindow == nil ? nil : Self.focusedWindow(in: target)
        )
    }

    private func shouldRestoreFocus(for target: NSRunningApplication) -> Bool {
        let isFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
        let currentWindow = isFrontmost && expectedWindow != nil ? Self.focusedWindow(in: target) : nil
        return Self.shouldRestoreFocus(isFrontmost: isFrontmost, expectedWindow: expectedWindow, currentWindow: currentWindow)
    }

    private static func bringToFront(_ target: NSRunningApplication, window: AXUIElement?) {
        if let window {
            AXUIElementSetMessagingTimeout(window, 0.15)
            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
        let application = AXUIElementCreateApplication(target.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.15)
        _ = AXUIElementSetAttributeValue(application, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        _ = target.activate()
    }

    /// Brings back the starting app/window and waits briefly until macOS confirms it is active and ready to accept paste.
    static func waitForDestination(
        timeout: Duration = .seconds(1),
        pollInterval: Duration = .milliseconds(40),
        reissueInterval: Duration = .milliseconds(300),
        settleDelay: Duration = .milliseconds(50),
        activate: () -> Void,
        isReady: () -> Bool,
        isAlive: () -> Bool = { true }
    ) async -> Bool {
        guard !Task.isCancelled, isAlive() else { return false }
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        activate()
        var nextActivate = clock.now + reissueInterval
        while !Task.isCancelled, isAlive() {
            if isReady() {
                if settleDelay > .zero {
                    try? await Task.sleep(for: settleDelay)
                    guard !Task.isCancelled, isAlive() else { return false }
                }
                return isReady()
            }
            let now = clock.now
            guard now < deadline else { return false }
            if now >= nextActivate {
                activate()
                nextActivate = now + reissueInterval
            }
            try? await Task.sleep(for: min(pollInterval, now.duration(to: deadline)))
        }
        return false
    }

    /// Whether a send may fire: Send to Claude needs a recorded field to compare, while a rule also accepts an app that exposed none.
    static func sendFocusMatches(_ expected: AXUIElement?, current: AXUIElement?, requiringRecorded: Bool) -> Bool {
        (expected != nil || !requiringRecorded) && focusMatches(expected, current: current)
    }

    static func sendWindowMatches(expectedFocus: AXUIElement?, expectedWindow: AXUIElement?, currentWindow: AXUIElement?) -> Bool {
        if expectedFocus != nil { return currentWindow == nil || windowMatches(expectedWindow, current: currentWindow) }
        return windowMatches(expectedWindow, current: currentWindow)
    }

    static func clipboardItems(_ pasteboard: NSPasteboard, pending: (items: [NSPasteboardItem], changeCount: Int)?) -> [NSPasteboardItem] {
        if let pending, pasteboard.changeCount == pending.changeCount { return pending.items }
        return pasteboard.pasteboardItems?.map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        } ?? []
    }
}

public enum OutputError: LocalizedError {
    case clipboard
    public var errorDescription: String? { L10n.tr("Could not write to the clipboard. Your transcript is still available in BetterWispr.") }
}
