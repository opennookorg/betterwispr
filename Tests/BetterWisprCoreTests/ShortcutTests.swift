import AppKit
@testable import BetterWisprCore
import Carbon.HIToolbox
import IOKit.hidsystem
import Testing
@testable import BetterWispr

@Test @MainActor func standaloneOptionDeliversOnePressAndReleaseForTheRecordedSide() throws {
    let listener = GlobalShortcut()
    let shortcut = try #require(DictationShortcut(keyCode: UInt32(kVK_Option), modifiers: [], key: "Left Option"))
    var transitions: [Bool] = []
    listener.onPress = { transitions.append(true) }
    listener.onRelease = { transitions.append(false) }
    let left = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELALTKEYMASK)).union(.option)
    let right = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)

    func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)))
        listener.handleModifierEvent(event, shortcut: shortcut)
    }

    try send(kVK_RightOption, right)
    try send(kVK_RightOption, [])
    try send(kVK_Option, left.union(.command))
    try send(kVK_Option, .command)
    #expect(transitions.isEmpty)

    try send(kVK_Option, left)
    try send(kVK_Option, left)
    try send(kVK_RightOption, left.union(right))
    try send(kVK_Option, right) // Releasing left must finish even while right is down.
    try send(kVK_RightOption, [])
    #expect(transitions == [true, false])

    try send(kVK_Option, left)
    try send(kVK_Option, .command) // Added modifiers must not swallow the release.
    #expect(transitions == [true, false, true, false])
    listener.unregister()
    try send(kVK_Option, [])
    #expect(transitions == [true, false, true, false])
}

@Test func twoPlainModifiersFormAChordShortcut() throws {
    let commandShift = try #require(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: .command, key: "Left Shift"))
    #expect(commandShift.isModifierOnly)
    #expect(commandShift.isPlainChord)
    #expect(commandShift.plainChordModifiers == [.command, .shift])
    #expect(commandShift.displayName == "⌘ ⇧")
    #expect(commandShift.usesShift)
    #expect(commandShift.cancelModifiers == [[], [.command, .shift]])
    let commandOptionShift = try #require(DictationShortcut(keyCode: UInt32(kVK_RightShift), modifiers: [.command, .option], key: "Right Shift"))
    #expect(commandOptionShift.isPlainChord)
    #expect(commandOptionShift.plainChordModifiers == [.command, .option, .shift])
    #expect(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: [.shift, .command], key: "Left Shift") == nil)
    #expect(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: [.function, .command], key: "Left Shift") == nil)
    #expect(DictationShortcut(keyCode: UInt32(kVK_Function), modifiers: .option, key: "Fn") == nil)
    #expect(DictationShortcut(keyCode: UInt32(kVK_Function), modifiers: [.option, .command], key: "Fn") == nil)
    #expect(DictationShortcut.fnControl.isPlainChord == false)
    #expect(DictationShortcut.optionSpace.isPlainChord == false)
}

@Test @MainActor func aChordRecordedFromEitherKeyIsOneShortcut() throws {
    let commandLast = try #require(DictationShortcut(keyCode: UInt32(kVK_Command), modifiers: .shift, key: "Left Command"))
    let shiftLast = try #require(DictationShortcut(keyCode: UInt32(kVK_RightShift), modifiers: .command, key: "Right Shift"))
    #expect(commandLast != shiftLast)
    #expect(commandLast.overlaps(shiftLast))
    #expect(!commandLast.overlaps(DictationShortcut.optionSpace))
    #expect(!commandLast.overlaps(nil))
    let shiftReturn = try #require(SendKeystroke(keyCode: UInt32(kVK_Return), modifiers: .shift, key: "Return"))
    #expect(SendAfterPaste.refusal(of: shiftReturn, shortcut: commandLast) == nil)
}

@Test @MainActor func chordPressesOnceAssembledAndReleasesWhenAMemberLifts() throws {
    let listener = GlobalShortcut()
    listener.chordPressDelay = 0
    let shortcut = try #require(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: .command, key: "Left Shift"))
    var transitions: [Bool] = []
    listener.onPress = { transitions.append(true) }
    listener.onRelease = { transitions.append(false) }
    let leftCommand = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)
    let leftShift = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELSHIFTKEYMASK)).union(.shift)
    let rightShift = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERSHIFTKEYMASK)).union(.shift)
    let leftOption = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELALTKEYMASK)).union(.option)

    func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)))
        listener.handleModifierEvent(event, shortcut: shortcut)
    }

    try send(kVK_Command, leftCommand)
    #expect(transitions.isEmpty)
    try send(kVK_Shift, leftCommand.union(leftShift))
    #expect(transitions == [true])
    try send(kVK_Command, leftShift) // Either member lifting releases.
    #expect(transitions == [true, false])
    try send(kVK_Shift, [])
    #expect(transitions == [true, false])

    try send(kVK_Command, leftCommand.union(rightShift)) // Either side of each key counts.
    #expect(transitions == [true, false, true])
    try send(kVK_RightShift, leftCommand)
    #expect(transitions == [true, false, true, false])

    try send(kVK_Command, leftCommand.union(leftOption)) // A foreign modifier held before the chord completes keeps it quiet.
    try send(kVK_Shift, leftCommand.union(leftOption).union(leftShift))
    try send(kVK_Shift, leftCommand.union(leftOption))
    try send(kVK_Command, leftOption)
    #expect(transitions == [true, false, true, false])

    try send(kVK_Option, leftOption)
    try send(kVK_Command, leftOption.union(leftCommand))
    try send(kVK_Shift, leftOption.union(leftCommand).union(leftShift))
    try send(kVK_Option, leftCommand.union(leftShift)) // Lifting the foreign modifier while the chord is held assembles it.
    #expect(transitions == [true, false, true, false, true])
    try send(kVK_Shift, leftCommand)
    try send(kVK_Command, [])
    #expect(transitions == [true, false, true, false, true, false])
    listener.unregister()
}

@Test @MainActor func chordTappedBeforeItsPressDelayDeliversPressAndReleaseTogether() throws {
    let listener = GlobalShortcut()
    listener.chordPressDelay = 0.5
    let shortcut = try #require(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: .command, key: "Left Shift"))
    var transitions: [Bool] = []
    listener.onPress = { transitions.append(true) }
    listener.onRelease = { transitions.append(false) }
    let leftCommand = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)
    let leftShift = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELSHIFTKEYMASK)).union(.shift)

    func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)))
        listener.handleModifierEvent(event, shortcut: shortcut)
    }

    try send(kVK_Command, leftCommand)
    try send(kVK_Shift, leftCommand.union(leftShift)) // The press waits out its delay.
    #expect(transitions.isEmpty)
    try send(kVK_Shift, leftCommand) // A fast tap still starts and stops in one gesture.
    #expect(transitions == [true, false])
    try send(kVK_Command, [])
    #expect(transitions == [true, false])
    listener.unregister()
}

@Test @MainActor func chordKeptQuietWhenARegularKeyTurnsItIntoAnotherShortcutsPrefix() throws {
    let listener = GlobalShortcut()
    listener.chordPressDelay = 0.5
    let shortcut = try #require(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: .command, key: "Left Shift"))
    var transitions: [Bool] = []
    listener.onPress = { transitions.append(true) }
    listener.onRelease = { transitions.append(false) }
    let leftCommand = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)
    let leftShift = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELSHIFTKEYMASK)).union(.shift)

    func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)))
        listener.handleModifierEvent(event, shortcut: shortcut)
    }

    try send(kVK_Command, leftCommand)
    try send(kVK_Shift, leftCommand.union(leftShift))
    listener.chordKeyDown() // ⌘ ⇧ 3 and friends stay another app's shortcut.
    try send(kVK_Shift, leftCommand)
    try send(kVK_Command, [])
    #expect(transitions.isEmpty)

    try send(kVK_Command, leftCommand) // The same gesture still dictates when no key follows.
    try send(kVK_Shift, leftCommand.union(leftShift))
    try send(kVK_Shift, leftCommand)
    #expect(transitions == [true, false])
    try send(kVK_Command, [])
    #expect(transitions == [true, false])
    listener.unregister()
}

@Test func escapeCancelsUnderTheModifiersStillHeldFromTheDictationShortcut() throws {
    let rightCommand = try #require(DictationShortcut(keyCode: UInt32(kVK_RightCommand), modifiers: [], key: "Right Command"))
    let rightOption = try #require(DictationShortcut(keyCode: UInt32(kVK_RightOption), modifiers: [], key: "Right Option"))
    let f5 = try #require(DictationShortcut(keyCode: UInt32(kVK_F5), modifiers: [], key: "F5"))
    let optionEscape = try #require(DictationShortcut(keyCode: UInt32(kVK_Escape), modifiers: .option, key: "Esc"))
    let controlShiftD = try #require(DictationShortcut(keyCode: UInt32(kVK_ANSI_D), modifiers: [.control, .shift], key: "D"))
    let commandOptionD = try #require(DictationShortcut(keyCode: UInt32(kVK_ANSI_D), modifiers: [.command, .option], key: "D"))
    let commandShift = try #require(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: .command, key: "Left Shift"))
    let commandOption = try #require(DictationShortcut(keyCode: UInt32(kVK_Option), modifiers: .command, key: "Left Option"))
    let commandOptionShift = try #require(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: [.command, .option], key: "Left Shift"))
    #expect(DictationShortcut.optionSpace.cancelModifiers == [[], .option])
    #expect(controlShiftD.cancelModifiers == [[], [.control, .shift]])
    #expect(rightOption.cancelModifiers == [[], .option])
    #expect(rightCommand.cancelModifiers == [[], .command])
    #expect(commandShift.cancelModifiers == [[], [.command, .shift]])
    #expect(commandOptionShift.cancelModifiers == [[], [.command, .option, .shift]])
    #expect(commandOption.cancelModifiers == [[]])
    #expect(commandOptionD.cancelModifiers == [[]]) // Command with Option stays Force Quit.
    #expect(f5.cancelModifiers == [[]])
    #expect(optionEscape.cancelModifiers == [[]])
    let fn = try #require(DictationShortcut(keyCode: UInt32(kVK_Function), modifiers: [], key: "Fn"))
    #expect(fn.cancelModifiers == [[]])
}

@Test @MainActor func aChordDictationCancelsWithEscapeWhileItsKeysAreHeld() throws {
    let dictation = GlobalShortcut()
    let cancel = GlobalShortcut(id: 2)
    dictation.chordPressDelay = 0
    let chord = try #require(DictationShortcut(keyCode: UInt32(kVK_Shift), modifiers: .command, key: "Left Shift"))
    #expect(cancel.register(keyCode: UInt32(kVK_Escape), modifiers: chord.cancelModifiers))
    var transitions: [String] = []
    dictation.onPress = { transitions.append("dictate") }
    dictation.onRelease = { transitions.append("stop") }
    cancel.onPress = { transitions.append("cancel") }
    cancel.onRelease = { transitions.append("cancel up") }
    let leftCommand = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)
    let leftShift = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELSHIFTKEYMASK)).union(.shift)

    func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)))
        dictation.handleModifierEvent(event, shortcut: chord)
    }

    func pressEscape(_ kind: Int) throws -> OSStatus {
        var event: EventRef?
        try #require(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, EventAttributes(kEventAttributeNone), &event) == noErr)
        let created = try #require(event)
        defer { ReleaseEvent(created) }
        var hotKey = EventHotKeyID(signature: 0x42575350, id: 2)
        try #require(SetEventParameter(created, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       MemoryLayout<EventHotKeyID>.size, &hotKey) == noErr)
        return cancel.handle(created)
    }

    try send(kVK_Command, leftCommand)
    try send(kVK_Shift, leftCommand.union(leftShift))
    #expect(transitions == ["dictate"])
    #expect(try pressEscape(kEventHotKeyPressed) == noErr) // Esc reaches the cancel with the chord still held.
    #expect(transitions == ["dictate", "cancel"])
    _ = try pressEscape(kEventHotKeyReleased)
    try send(kVK_Shift, leftCommand) // The chord's own release still pairs its press.
    #expect(transitions == ["dictate", "cancel", "cancel up", "stop"])
    dictation.unregister()
    cancel.unregister()
}

@Test @MainActor func aSingleModifierDictationStillCancelsWithEscape() throws {
    let shortcut = try #require(DictationShortcut(keyCode: UInt32(kVK_RightOption), modifiers: [], key: "Right Option"))
    #expect(shortcut.cancelModifiers.contains([])) // Esc alone keeps working once the modifier is let go.
    let cancel = GlobalShortcut(id: 2)
    var fired = 0
    cancel.onPress = { fired += 1 }
    var event: EventRef?
    try #require(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event) == noErr)
    let created = try #require(event)
    defer { ReleaseEvent(created) }
    var hotKey = EventHotKeyID(signature: 0x42575350, id: 2)
    try #require(SetEventParameter(created, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   MemoryLayout<EventHotKeyID>.size, &hotKey) == noErr)
    #expect(cancel.handle(created) == noErr)
    #expect(fired == 1)
    cancel.unregister()
}

@Test func shiftHoldsBackReturnOnlyWhenTheShortcutDoesNotUseIt() throws {
    let controlShiftD = try #require(DictationShortcut(keyCode: UInt32(kVK_ANSI_D), modifiers: [.control, .shift], key: "D"))
    let rightShift = try #require(DictationShortcut(keyCode: UInt32(kVK_RightShift), modifiers: [], key: "Right Shift"))
    let fn = try #require(DictationShortcut(keyCode: UInt32(kVK_Function), modifiers: [], key: "Fn"))
    #expect(!DictationShortcut.optionSpace.usesShift)
    #expect(!fn.usesShift)
    #expect(controlShiftD.usesShift)
    #expect(rightShift.usesShift)
}

@Test @MainActor func eachShortcutAnswersOnlyItsOwnCarbonHotKey() throws {
    let dictation = GlobalShortcut()
    let cancel = GlobalShortcut(id: 2)
    var fired: [String] = []
    dictation.onPress = { fired.append("dictation press") }
    dictation.onRelease = { fired.append("dictation release") }
    cancel.onPress = { fired.append("cancel press") }
    cancel.onRelease = { fired.append("cancel release") }

    func send(_ kind: Int, signature: OSType = 0x42575350, id: UInt32) throws -> [OSStatus] {
        var event: EventRef?
        try #require(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, EventAttributes(kEventAttributeNone), &event) == noErr)
        let created = try #require(event)
        defer { ReleaseEvent(created) }
        var hotKey = EventHotKeyID(signature: signature, id: id)
        try #require(SetEventParameter(created, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       MemoryLayout<EventHotKeyID>.size, &hotKey) == noErr)
        return [dictation.handle(created), cancel.handle(created)]
    }

    let handled = OSStatus(noErr)
    let passed = OSStatus(eventNotHandledErr)
    #expect(try send(kEventHotKeyPressed, id: 2) == [passed, handled])
    #expect(fired == ["cancel press"])
    #expect(try send(kEventHotKeyPressed, id: 1) == [handled, passed])
    #expect(try send(kEventHotKeyReleased, id: 1) == [handled, passed])
    #expect(fired == ["cancel press", "dictation press", "dictation release"])
    #expect(try send(kEventHotKeyPressed, signature: 0x4F544852, id: 1) == [passed, passed])
    #expect(try send(kEventHotKeyPressed, signature: 0x4F544852, id: 2) == [passed, passed])
    #expect(fired == ["cancel press", "dictation press", "dictation release"])
}

@Test @MainActor func aShortcutThatGoesAwayFreesItsKeyForTheNextOne() throws {
    let f16 = try #require(DictationShortcut(keyCode: UInt32(kVK_F16), modifiers: [], key: "F16"))
    for _ in 0..<20 {
        try GlobalShortcut(id: 8).register(f16)
    }
}

@Test @MainActor func standaloneFnDeliversPressAndReleaseOnlyWhenAlone() throws {
    let listener = GlobalShortcut()
    let shortcut = try #require(DictationShortcut(keyCode: UInt32(kVK_Function), modifiers: [], key: "Fn"))
    var transitions: [Bool] = []
    listener.onPress = { transitions.append(true) }
    listener.onRelease = { transitions.append(false) }

    func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)))
        listener.handleModifierEvent(event, shortcut: shortcut)
    }

    try send(kVK_Function, [.function, .command])
    try send(kVK_Function, .command)
    #expect(transitions.isEmpty)

    try send(kVK_Function, .function)
    try send(kVK_Function, [])
    #expect(transitions == [true, false])
}

@Test @MainActor func fnControlDeliversPressAndReleaseInEitherOrderOnlyWithNothingElseHeld() throws {
    let listener = GlobalShortcut()
    let shortcut = DictationShortcut.fnControl
    #expect(shortcut.isModifierOnly && shortcut.displayName == "fn ⌃" && shortcut.spokenName == "Fn Control")
    #expect(DictationShortcut(keyCode: UInt32(kVK_Control), modifiers: .function, key: "Left Control") == shortcut)
    #expect(DictationShortcut(keyCode: UInt32(kVK_Control), modifiers: [.function, .option], key: "Left Control") == nil)
    #expect(DictationShortcut(keyCode: UInt32(kVK_Function), modifiers: .function, key: "Fn") == nil)
    var transitions: [Bool] = []
    listener.onPress = { transitions.append(true) }
    listener.onRelease = { transitions.append(false) }
    let control = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCTLKEYMASK)).union(.control)

    func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(keyCode)))
        listener.handleModifierEvent(event, shortcut: shortcut)
    }

    try send(kVK_Control, control)
    try send(kVK_Control, [])
    try send(kVK_Function, .function)
    try send(kVK_Control, control.union([.function, .command]))
    try send(kVK_Control, [])
    try send(kVK_Function, [])
    #expect(transitions.isEmpty)

    try send(kVK_Function, .function)
    try send(kVK_Control, control.union(.function))
    try send(kVK_Function, control)
    try send(kVK_Control, [])
    try send(kVK_Control, control)
    try send(kVK_Function, control.union(.function))
    try send(kVK_Control, .function)
    try send(kVK_Function, [])
    #expect(transitions == [true, false, true, false])
}

@Test func savedSettingsWithoutAFormatShortcutGetFnControl() throws {
    let saved = try JSONEncoder().encode(AppSettings())
    var object = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
    object.removeValue(forKey: "formatShortcut")
    let settings = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(settings.formatShortcut == .fnControl)
}

@Test @MainActor func cancelShortcutRefusesTheDictationShortcutAndAModifierAloneThenSavesAKeyAndClears() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(store: LocalStore(directory: folder), startsServices: false)
    let leftOption = try #require(DictationShortcut(keyCode: UInt32(kVK_Option), modifiers: [], key: "Left Option"))
    let fn = try #require(DictationShortcut(keyCode: UInt32(kVK_Function), modifiers: [], key: "Fn"))
    let f19 = try #require(DictationShortcut(keyCode: UInt32(kVK_F19), modifiers: [], key: "F19"))

    model.changeCancelShortcut(model.settings.shortcut)
    #expect(model.settings.cancelShortcut == nil)
    model.changeCancelShortcut(leftOption)
    #expect(model.settings.cancelShortcut == nil)
    model.changeCancelShortcut(fn)
    #expect(model.settings.cancelShortcut == nil)
    model.changeCancelShortcut(f19)
    #expect(model.settings.cancelShortcut == f19)
    model.applyDictationTriggers(pushToTalk: [.keyboard(f19)], handsFree: [])
    #expect(model.settings.primaryShortcut == .optionSpace)
    model.changeCancelShortcut(nil)
    #expect(model.settings.cancelShortcut == nil)
}

@Test @MainActor func selectedTextShortcutRefusesAModifierAloneAndTheOtherShortcutsThenHoldsAKeyUntilCleared() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(store: LocalStore(directory: folder), startsServices: false)
    let leftOption = try #require(DictationShortcut(keyCode: UInt32(kVK_Option), modifiers: [], key: "Left Option"))
    let f17 = try #require(DictationShortcut(keyCode: UInt32(kVK_F17), modifiers: [], key: "F17"))
    let f18 = try #require(DictationShortcut(keyCode: UInt32(kVK_F18), modifiers: [], key: "F18"))
    let f20 = try #require(DictationShortcut(keyCode: UInt32(kVK_F20), modifiers: [], key: "F20"))
    let optionEscape = try #require(DictationShortcut(keyCode: UInt32(kVK_Escape), modifiers: [.option], key: "Esc"))
    let other = GlobalShortcut(id: 9)
    let occupied = GlobalShortcut(id: 10)
    defer { other.unregister(); occupied.unregister() }

    model.changeSelectedTextShortcut(leftOption)
    model.changeSelectedTextShortcut(optionEscape)
    model.changeSelectedTextShortcut(model.settings.shortcut)
    model.changeCancelShortcut(f17)
    model.changeSelectedTextShortcut(f17)
    #expect(model.settings.selectedTextShortcut == nil)

    model.changeSelectedTextShortcut(f18)
    #expect(model.settings.selectedTextShortcut == f18)
    #expect(AppModel(store: LocalStore(directory: folder), startsServices: false).settings.selectedTextShortcut == f18)
    #expect(throws: ShortcutError.self) { try other.register(f18) }
    try occupied.register(f20)
    model.changeSelectedTextShortcut(f20)
    #expect(model.settings.selectedTextShortcut == f18)
    #expect(throws: ShortcutError.self) { try other.register(f18) }
    occupied.unregister()
    model.suspendShortcut()
    model.applyDictationTriggers(pushToTalk: [.keyboard(f18)], handsFree: [])
    model.suspendShortcut()
    model.changeCancelShortcut(f18)
    #expect(model.settings.primaryShortcut == .optionSpace)
    #expect(model.settings.cancelShortcut == f17)

    model.registerShortcut()
    #expect(throws: ShortcutError.self) { try other.register(f18) }
    model.changeSelectedTextShortcut(nil)
    #expect(model.settings.selectedTextShortcut == nil)
    #expect(AppModel(store: LocalStore(directory: folder), startsServices: false).settings.selectedTextShortcut == nil)
    try other.register(f18)
}

@MainActor @Test func pastePressesCommandAsItsOwnKeyAroundV() throws {
    let events = try #require(FocusedAppIntegration.pasteKeystroke(vKey: 9))
    #expect(events.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
    #expect(events.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [0x37, 9, 9, 0x37])
    #expect(events.map { $0.flags.contains(.maskCommand) } == [true, true, true, false])
    #expect(events.map { $0.flags.contains(FocusedAppIntegration.leftCommandDeviceFlag) } == [true, true, true, false])
}

@MainActor @Test func pastePressesTheKeyThatTypesVInTheCurrentLayout() throws {
    let dvorakV = CGKeyCode(kVK_ANSI_Period)
    let events = try #require(FocusedAppIntegration.pasteKeystroke(vKey: dvorakV))
    #expect(events.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [0x37, Int64(dvorakV), Int64(dvorakV), 0x37])
}

@Test func theKeyThatTypesACharacterFollowsTheLayout() {
    let dvorak: [CGKeyCode: String] = [CGKeyCode(kVK_ANSI_V): "k", CGKeyCode(kVK_ANSI_Period): "v", CGKeyCode(kVK_ANSI_I): "c"]
    #expect(FocusedAppIntegration.keyCode(typing: "v") { dvorak[$0] } == CGKeyCode(kVK_ANSI_Period))
    #expect(FocusedAppIntegration.keyCode(typing: "c") { dvorak[$0] } == CGKeyCode(kVK_ANSI_I))
    let qwertyWithCommand: [CGKeyCode: String] = [CGKeyCode(kVK_ANSI_V): "v", CGKeyCode(kVK_ANSI_C): "c"]
    #expect(FocusedAppIntegration.keyCode(typing: "v") { qwertyWithCommand[$0] } == CGKeyCode(kVK_ANSI_V))
    #expect(FocusedAppIntegration.keyCode(typing: "v") { _ in "м" } == nil)
}

@MainActor @Test func aCharacterNoKeyTypesFallsBackToTheANSIKey() {
    #expect(FocusedAppIntegration.commandKeyCode(typing: "\u{1F600}", fallback: CGKeyCode(kVK_ANSI_V)) == CGKeyCode(kVK_ANSI_V))
}

@MainActor @Test func screenSharingClipboardMenuTitlesAreFoundInEveryLanguage() {
    let app = URL(fileURLWithPath: "/System/Applications/Utilities/Screen Sharing.app")
    let send = FocusedAppIntegration.menuTitles(FocusedAppIntegration.sendClipboardKey, in: app)
    let shared = FocusedAppIntegration.menuTitles(FocusedAppIntegration.sharedClipboardKey, in: app)
    #expect(send.isSuperset(of: ["Send Clipboard", "Zwischenablage senden", "クリップボードを送信"]))
    #expect(!send.contains("Get Clipboard"))
    #expect(shared.contains("Use Shared Clipboard"))
    #expect(shared.count > 30)
    #expect(send.isDisjoint(with: shared))
    #expect(FocusedAppIntegration.menuTitles(FocusedAppIntegration.sendClipboardKey, in: nil).isEmpty)
}

@Test @MainActor func sendToClaudeLeavesTheShiftVariantAvailableForTheConfiguredCancelShortcut() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(store: LocalStore(directory: folder), startsServices: false)
    let f18 = try #require(DictationShortcut(keyCode: UInt32(kVK_F18), modifiers: [], key: "F18"))
    let shiftF18 = try #require(DictationShortcut(keyCode: UInt32(kVK_F18), modifiers: [.shift], key: "F18"))
    let cancel = GlobalShortcut(id: 11)
    defer { cancel.unregister(); model.suspendShortcut() }
    model.settings.cancelShortcut = shiftF18
    model.settings.sendToClaude = true
    model.applyDictationTriggers(pushToTalk: [.keyboard(f18)], handsFree: [])
    model.registerShortcut()
    try cancel.register(shiftF18)
    #expect(throws: ShortcutError.self) { try cancel.register(f18) }
}

@Test @MainActor func aRecorderThatLostTheCaptureLeavesTheShortcutSuspended() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(store: LocalStore(directory: folder), startsServices: false)
    let f16 = try #require(DictationShortcut(keyCode: UInt32(kVK_F16), modifiers: [], key: "F16"))
    let other = GlobalShortcut(id: 11)
    defer { other.unregister(); model.suspendShortcut() }
    model.applyDictationTriggers(pushToTalk: [.keyboard(f16)], handsFree: [])
    #expect(throws: ShortcutError.self) { try other.register(f16) }

    let first = UUID()
    let second = UUID()
    model.beginKeyCapture(first)
    #expect(model.capturingRecorder == first)
    model.beginKeyCapture(second)
    model.endKeyCapture(first)
    #expect(model.capturingRecorder == second)
    try other.register(f16)
    other.unregister()

    model.endKeyCapture(second)
    #expect(model.capturingRecorder == nil)
    #expect(throws: ShortcutError.self) { try other.register(f16) }
}
