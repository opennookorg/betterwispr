import AppKit
import BetterWisprCore
import Carbon
import IOKit.hidsystem
import OSLog

@MainActor
protocol DictationHotKey: AnyObject {
    var isRegistered: Bool { get }
    var wantsShift: Bool { get }
    var onPress: (() -> Void)? { get set }
    var onRelease: (() -> Void)? { get set }
    /// When the keys behind the current press went down, so a held chord counts from its start.
    var pressStartedAt: Date? { get }
    /// Called when another modifier goes down while this one is held, which makes the press a chord.
    var onChordWhilePressed: (() -> Void)? { get set }

    func register(_ shortcut: DictationShortcut, withShift: Bool) throws
    func unregister()
}

@MainActor
final class GlobalShortcut: DictationHotKey {
    private let identifier: EventHotKeyID
    private var hotKeys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var modifierPressed = false
    private var keyDownLocal: Any?
    private var keyDownGlobal: Any?
    private var chordCovered = false
    /// When every member key of the chord first went down, kept while a foreign modifier delays its assembly.
    private var chordMembersAt: Date?
    private var chordPressDelivered = false
    private var chordSuppressed = false
    private var chordPressWork: DispatchWorkItem?
    /// Seconds an assembled chord waits for a regular key that would make it another shortcut's prefix before its press is delivered.
    var chordPressDelay: TimeInterval = 0.15
    /// When the keys behind the current press went down, so a press delivered after `chordPressDelay` still counts the hold from the start.
    private(set) var pressStartedAt: Date?
    /// Whether Shift with the shortcut was asked for, to dictate without sending to Claude; registering it can fail.
    private(set) var wantsShift = false
    var isRegistered: Bool { !hotKeys.isEmpty || localMonitor != nil }
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onChordWhilePressed: (() -> Void)?

    init(id: UInt32 = 1) {
        identifier = EventHotKeyID(signature: 0x42575350, id: id)
    }

    isolated deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }

    func register(_ shortcut: DictationShortcut, withShift: Bool = false) throws {
        unregister()
        wantsShift = withShift
        if shortcut.isModifierOnly {
            guard AXIsProcessTrusted() else { throw ShortcutError.accessibilityRequired }
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated { self?.handleModifierEvent(event, shortcut: shortcut) }
                return event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated { self?.handleModifierEvent(event, shortcut: shortcut) }
            }
            if shortcut.isPlainChord {
                keyDownLocal = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    MainActor.assumeIsolated { self?.chordKeyDown() }
                    return event
                }
                keyDownGlobal = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
                    MainActor.assumeIsolated { self?.chordKeyDown() }
                }
            }
            guard localMonitor != nil, globalMonitor != nil,
                  !shortcut.isPlainChord || (keyDownLocal != nil && keyDownGlobal != nil) else {
                unregister()
                throw ShortcutError.monitorUnavailable
            }
            return
        }
        guard register(keyCode: shortcut.keyCode, modifiers: [shortcut.modifiers]) else { throw ShortcutError.unavailable(shortcut) }
        // Best effort: another app may own the Shift combination, and the plain shortcut still works.
        if withShift, !shortcut.usesShift { _ = addHotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers.union(.shift)) }
    }

    @discardableResult
    func register(keyCode: UInt32, modifiers: [ShortcutModifiers]) -> Bool {
        unregister()
        guard installHandler() else { return false }
        return modifiers.map { addHotKey(keyCode: keyCode, modifiers: $0) }.allSatisfy { $0 }
    }

    private func addHotKey(keyCode: UInt32, modifiers: ShortcutModifiers) -> Bool {
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers.rawValue, identifier, GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr, let hotKey else {
            Logger(subsystem: "org.betterwispr.app", category: "GlobalShortcut").error("Hot key registration failed: id=\(self.identifier.id) keyCode=\(keyCode) modifiers=\(modifiers.symbols, privacy: .public) status=\(status)")
            return false
        }
        hotKeys.append(hotKey)
        return true
    }

    func unregister() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys = []
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let keyDownLocal { NSEvent.removeMonitor(keyDownLocal) }
        if let keyDownGlobal { NSEvent.removeMonitor(keyDownGlobal) }
        localMonitor = nil
        globalMonitor = nil
        keyDownLocal = nil
        keyDownGlobal = nil
        modifierPressed = false
        chordPressWork?.cancel()
        chordPressWork = nil
        chordCovered = false
        chordPressDelivered = false
        chordSuppressed = false
        pressStartedAt = nil
        chordMembersAt = nil
    }

    func handleModifierEvent(_ event: NSEvent, shortcut: DictationShortcut) {
        if shortcut.isPlainChord, event.type == .flagsChanged { return handlePlainChordEvent(event, shortcut: shortcut) }
        let chord = shortcut.modifiers.contains(.function)
        guard event.type == .flagsChanged, let mask = Self.modifierMasks[Int(shortcut.keyCode)] else { return }
        // Another modifier went down while this one is held, so the press is a chord rather than a dictation of its own.
        if modifierPressed, event.keyCode != shortcut.keyCode,
           let other = Self.modifierMasks[Int(event.keyCode)],
           event.modifierFlags.rawValue & UInt(other) != 0 {
            onChordWhilePressed?()
        }
        guard chord || event.keyCode == shortcut.keyCode else { return }
        let pressed = event.modifierFlags.rawValue & UInt(mask) != 0 && (!chord || event.modifierFlags.contains(.function))
        guard pressed != modifierPressed else { return }
        // Only start with this modifier alone; always deliver its matching release.
        if pressed {
            let flags = event.modifierFlags.intersection([.control, .option, .shift, .command, .function])
            let ownFlag: NSEvent.ModifierFlags = switch DictationShortcut.modifier(for: shortcut.keyCode) {
            case .control: .control
            case .option: .option
            case .shift: .shift
            case .command: .command
            case .function: .function
            default: []
            }
            guard flags == ownFlag.union(chord ? .function : []) else { return }
        }
        modifierPressed = pressed
        pressStartedAt = pressed ? Date() : nil
        (pressed ? onPress : onRelease)?()
    }

    private func handlePlainChordEvent(_ event: NSEvent, shortcut: DictationShortcut) {
        let down = Self.chordKeys.filter { shortcut.plainChordModifiers.contains($0.key) }.map(\.value)
        let covered = down.allSatisfy { event.modifierFlags.rawValue & UInt($0.mask) != 0 }
        if !covered { chordMembersAt = nil } else if chordMembersAt == nil { chordMembersAt = Date() }
        guard covered != chordCovered else { return }
        if covered {
            let memberFlags = down.reduce(NSEvent.ModifierFlags()) { $0.union($1.flag) }
            guard event.modifierFlags.intersection([.control, .option, .shift, .command, .function]) == memberFlags else { return }
            chordCovered = true
            pressStartedAt = chordMembersAt ?? Date()
            scheduleChordPress()
        } else {
            chordCovered = false
            finishChord()
        }
    }

    private func scheduleChordPress() {
        guard chordPressDelay > 0 else {
            chordPressDelivered = true
            onPress?()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.chordCovered, !self.chordSuppressed else { return }
                self.chordPressWork = nil
                self.chordPressDelivered = true
                self.onPress?()
            }
        }
        chordPressWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + chordPressDelay, execute: work)
    }

    private func finishChord() {
        chordPressWork?.cancel()
        chordPressWork = nil
        let tapped = !chordPressDelivered && !chordSuppressed
        let delivered = chordPressDelivered
        chordPressDelivered = false
        chordSuppressed = false
        if tapped { onPress?() }
        if tapped || delivered { onRelease?() }
        pressStartedAt = nil
    }

    func chordKeyDown() {
        guard chordCovered, !chordPressDelivered, !chordSuppressed else { return }
        chordPressWork?.cancel()
        chordPressWork = nil
        chordSuppressed = true
    }

    private static let chordKeys: [ShortcutModifiers: (mask: Int32, flag: NSEvent.ModifierFlags)] = [
        .control: (NX_DEVICELCTLKEYMASK | NX_DEVICERCTLKEYMASK, .control),
        .option: (NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK, .option),
        .shift: (NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK, .shift),
        .command: (NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK, .command),
    ]

    private static let modifierMasks: [Int: Int32] = [
        kVK_Control: NX_DEVICELCTLKEYMASK, kVK_RightControl: NX_DEVICERCTLKEYMASK,
        kVK_Option: NX_DEVICELALTKEYMASK, kVK_RightOption: NX_DEVICERALTKEYMASK,
        kVK_Shift: NX_DEVICELSHIFTKEYMASK, kVK_RightShift: NX_DEVICERSHIFTKEYMASK,
        kVK_Command: NX_DEVICELCMDKEYMASK, kVK_RightCommand: NX_DEVICERCMDKEYMASK,
        kVK_Function: NX_SECONDARYFNMASK
    ]

    func handle(_ event: EventRef) -> OSStatus {
        var received = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                MemoryLayout<EventHotKeyID>.size, nil, &received) == noErr,
              received.signature == identifier.signature, received.id == identifier.id else { return OSStatus(eventNotHandledErr) }
        let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        pressStartedAt = pressed ? Date() : nil
        (pressed ? onPress : onRelease)?()
        return noErr
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let context = Unmanaged.passUnretained(self).toOpaque()
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated { Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue().handle(event) }
        }, specs.count, &specs, context, &handler) == noErr
    }
}

enum ShortcutError: LocalizedError {
    case unavailable(DictationShortcut)
    case accessibilityRequired
    case monitorUnavailable
    case alreadyAssigned(DictationShortcut)
    case alreadyAssignedTrigger(DictationTrigger)
    case needsKey
    case cancelsDictation
    var errorDescription: String? {
        switch self {
        case .unavailable(let shortcut): L10n.tr("%@ is used by another app.", String(shortcut.displayName))
        case .accessibilityRequired: L10n.tr("Allow Accessibility in Settings to use a modifier key by itself.")
        case .monitorUnavailable: L10n.tr("Couldn’t listen for the modifier key. Try choosing the shortcut again.")
        case .alreadyAssigned(let shortcut): L10n.tr("%@ is already BetterWispr’s other shortcut.", String(shortcut.displayName))
        case .alreadyAssignedTrigger(let trigger): L10n.tr("%@ is already used for dictation.", String(trigger.displayName))
        case .needsKey: L10n.tr("This shortcut needs a key, not a modifier alone.")
        case .cancelsDictation: L10n.tr("Esc cancels a dictation, so this shortcut can’t use it.")
        }
    }
}
