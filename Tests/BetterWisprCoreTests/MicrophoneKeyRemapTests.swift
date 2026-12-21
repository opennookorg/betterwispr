import AppKit
import Darwin
import Foundation
import Testing
@testable import BetterWispr
@testable import BetterWisprCore

/// The app makes one shortcut per id, so the fixed function-key listener never shares an object with a trigger.
@MainActor private func triggerFactory(_ key: TestDictationHotKey) -> (UInt32) -> any DictationHotKey {
    let functionKey = TestDictationHotKey()
    return { id in id == 20 ? functionKey : key }
}

@Test @MainActor func microphoneRemapPreservesUnrelatedRulesAndRefusesConflicts() throws {
    let microphone = MicrophoneKeyRemap.microphoneToF5
    let capsToEscape = MicrophoneKeyRemap.Rule(source: 0x700000039, destination: 0x700000029)
    #expect(try MicrophoneKeyRemap.addingRule(to: [capsToEscape]) == [capsToEscape, microphone])

    for existing in [
        microphone,
        .init(source: microphone.source, destination: capsToEscape.destination),
        .init(source: microphone.destination, destination: capsToEscape.destination),
        .init(source: capsToEscape.source, destination: microphone.destination)
    ] {
        #expect(throws: MicrophoneKeyRemap.RemapError.self) {
            try MicrophoneKeyRemap.addingRule(to: [existing])
        }
    }
}

@MainActor
private final class RemapFixture {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var boot = "first-boot"
    var services = "Services:\n0x0 0x0 0x11e 1 6 0x100000cad FIFO Keyboard Internal (null) 1\nDevices:"
    var mapping = "(null)"
    var writes = 0
    var refusesWrite = false
    var onReadMapping: (() throws -> Void)?

    func makeRemap() -> MicrophoneKeyRemap {
        MicrophoneKeyRemap(directory: directory, runCommand: { [self] arguments in
            if arguments.first == "list" { return services }
            try onReadMapping?()
            return "RegistryID Key Value\n100000cad UserKeyMapping \(mapping)"
        }, bootSession: { [self] in boot }, writeCommand: { [self] arguments, _ in
            writes += 1
            if refusesWrite { throw MicrophoneKeyRemap.RemapError.write }
            let json = try #require(arguments.last)
            let payload = try JSONDecoder().decode([String: [[String: UInt64]]].self, from: Data(json.utf8))
            let rows = try #require(payload["UserKeyMapping"])
            mapping = "(" + rows.map { row in
                "{" + row.map { "\($0.key) = \($0.value);" }.joined() + "}"
            }.joined(separator: ",") + ")"
        })
    }
}

@Test @MainActor func activationConflictDoesNotRemoveAnIdenticalForeignMapping() {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    var reads = 0
    fixture.onReadMapping = { [unowned fixture] in
        reads += 1
        if reads == 2 {
            fixture.mapping = "({HIDKeyboardModifierMappingSrc = 51539607759; HIDKeyboardModifierMappingDst = 30064771134;})"
        }
    }
    let remap = fixture.makeRemap()
    #expect(throws: MicrophoneKeyRemap.RemapError.conflict) { try remap.enable() }
    #expect(fixture.writes == 0)
    #expect(fixture.mapping.contains("51539607759"))
    #expect(!remap.needsRecovery)
}

@Test @MainActor func recoveryDiscardsPreparedJournalWithoutTouchingTheKeyboard() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
    let journal = #"{"boot":"first-boot","serviceID":4294970589,"previous":[],"preparedOnly":true}"#
    try Data(journal.utf8).write(to: fixture.directory.appendingPathComponent("microphone-key-remap.json"))
    fixture.onReadMapping = { Issue.record("Prepared recovery should not read the keyboard") }
    let remap = fixture.makeRemap()
    try remap.restore()
    #expect(!remap.needsRecovery)
    #expect(fixture.writes == 0)
}

@Test @MainActor func failedOwnerRestorationKeepsTheLockUntilRetrySucceeds() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let owner = fixture.makeRemap()
    try owner.enable()
    fixture.refusesWrite = true
    #expect(throws: MicrophoneKeyRemap.RemapError.write) { try owner.restore() }
    fixture.refusesWrite = false
    let other = fixture.makeRemap()
    #expect(throws: MicrophoneKeyRemap.RemapError.inUse) { try other.restore() }
    #expect(fixture.writes == 2)
    try owner.restore()
    #expect(!other.needsRecovery)
    #expect(fixture.mapping == "()")
}

@Test @MainActor func failedActivationRollbackKeepsTheLockUntilRetrySucceeds() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    fixture.onReadMapping = { [unowned fixture] in
        // The first write applied the mapping, but its verification failed.
        if fixture.writes == 1, !fixture.refusesWrite {
            fixture.refusesWrite = true
            throw MicrophoneKeyRemap.RemapError.write
        }
    }
    let owner = fixture.makeRemap()
    #expect(throws: MicrophoneKeyRemap.RemapError.write) { try owner.enable() }
    #expect(owner.needsRecovery)
    #expect(fixture.writes == 2)
    #expect(fixture.mapping.contains("51539607759"))

    let other = fixture.makeRemap()
    fixture.refusesWrite = false
    #expect(throws: MicrophoneKeyRemap.RemapError.inUse) { try other.restore() }
    try owner.restore()
    #expect(!other.needsRecovery)
    #expect(fixture.mapping == "()")
}

@MainActor
private final class TestDictationHotKey: DictationHotKey {
    var isRegistered = false
    var wantsShift = false
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onChordWhilePressed: (() -> Void)?
    var occupied = true
    var attempts: [DictationShortcut] = []
    var pressStartedAt: Date?

    func register(_ shortcut: DictationShortcut, withShift: Bool) throws {
        unregister()
        attempts.append(shortcut)
        guard !occupied else { throw ShortcutError.unavailable(shortcut) }
        wantsShift = withShift
        isRegistered = true
    }

    func unregister() { isRegistered = false }
}

private enum RecoveryTiming: CaseIterable {
    case idle, dictating, dictatingWithShortcutCapture
}

@Test @MainActor func aFailedRemapWriteLeavesTheMicrophoneKeyOptionOff() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let remap = fixture.makeRemap()
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let store = LocalStore(directory: fixture.directory)
    let model = AppModel(store: store, startsServices: false, microphoneKeyRemap: remap,
                         makeTriggerShortcut: triggerFactory(hotKey))
    model.applyDictationTriggers(pushToTalk: [.keyboard(.f5)], handsFree: [])
    fixture.refusesWrite = true
    model.setMicrophoneKeyRemapped(true)
    #expect(!model.microphoneKeyRemapped)
    #expect(!model.microphoneKeyOptionEnabled)
    #expect(!remap.needsRecovery)
    #expect(model.microphoneKeyError != nil)
    #expect(try store.load().settings.usesInternalMicrophoneKey == false)
    #expect(fixture.mapping == "(null)")

    fixture.refusesWrite = false
    model.setMicrophoneKeyRemapped(true)
    #expect(model.microphoneKeyRemapped)
    #expect(model.microphoneKeyOptionEnabled)
}

@Test @MainActor func theMicrophoneKeyWorksWithAnF5HandsFreeTrigger() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let store = LocalStore(directory: fixture.directory)
    var state = SavedState()
    state.settings.dictationMode = .toggle
    state.settings.shortcut = .f5
    state.settings.usesInternalMicrophoneKey = true
    // A workspace saved before triggers existed has no trigger keys at all, so the migration branch runs.
    try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
    var savedSettings = try #require(json["settings"] as? [String: Any])
    savedSettings["pushToTalkTriggers"] = nil
    savedSettings["handsFreeTriggers"] = nil
    json["settings"] = savedSettings
    try JSONSerialization.data(withJSONObject: json).write(to: store.stateURL)
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                         makeTriggerShortcut: triggerFactory(hotKey))
    // A toggle shortcut saved before triggers existed migrates to hands-free, and keeps its microphone key.
    #expect(model.settings.handsFreeTriggers == [.keyboard(.f5)])
    #expect(model.settings.hasMicrophoneKeyTrigger)
    model.startDictationShortcut()
    #expect(model.microphoneKeyRemapped)
    #expect(model.microphoneKeyOptionEnabled)
    #expect(fixture.mapping.contains("51539607759"))
    #expect(try store.load().settings.usesInternalMicrophoneKey)
}

@Test @MainActor func removingTheHandsFreeF5TriggerRestoresTheMicrophoneKey() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let remap = fixture.makeRemap()
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let store = LocalStore(directory: fixture.directory)
    let model = AppModel(store: store, startsServices: false, microphoneKeyRemap: remap,
                         makeTriggerShortcut: triggerFactory(hotKey))
    model.applyDictationTriggers(pushToTalk: [], handsFree: [.keyboard(.f5)])
    #expect(model.settings.hasMicrophoneKeyTrigger)
    model.setMicrophoneKeyRemapped(true)
    #expect(model.microphoneKeyRemapped)
    #expect(fixture.mapping.contains("51539607759"))

    // Moving the F5 rule off the hands-free list gives the key back and turns the option off.
    model.applyDictationTriggers(pushToTalk: [.keyboard(.optionSpace)], handsFree: [])
    #expect(!model.microphoneKeyRemapped)
    #expect(!model.microphoneKeyOptionEnabled)
    #expect(fixture.mapping == "()")
    #expect(!remap.needsRecovery)
    #expect(try store.load().settings.usesInternalMicrophoneKey == false)
}

@Test @MainActor func aWorkspaceWhoseMicrophoneKeyLostItsF5TriggerDropsThePreferenceAtLaunch() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let store = LocalStore(directory: fixture.directory)
    var state = SavedState()
    state.settings.shortcut = .optionSpace
    state.settings.usesInternalMicrophoneKey = true
    try store.save(state)
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                         makeTriggerShortcut: triggerFactory(hotKey))
    #expect(!model.settings.hasMicrophoneKeyTrigger)
    model.startDictationShortcut()
    #expect(!model.microphoneKeyRemapped)
    #expect(!model.microphoneKeyOptionEnabled)
    #expect(fixture.writes == 0)
    #expect(try store.load().settings.usesInternalMicrophoneKey == false)
}

@Test(arguments: RecoveryTiming.allCases)
@MainActor private func launchRetriesRecoveryAfterTheWriterReleasesTheLock(timing: RecoveryTiming) async throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    var owner: MicrophoneKeyRemap? = fixture.makeRemap()
    try owner?.enable()
    let recovery = fixture.makeRemap()
    let hotKey = TestDictationHotKey()
    let model = AppModel(store: LocalStore(directory: fixture.directory), startsServices: false,
                         microphoneKeyRemap: recovery, makeTriggerShortcut: triggerFactory(hotKey))
    model.settings.pushToTalkTriggers = [.keyboard(.f5)]
    let retry = try #require(model.startDictationShortcut(retryDelay: .zero))
    let recorder = UUID()
    if timing == .dictatingWithShortcutCapture { model.beginKeyCapture(recorder) }
    if timing != .idle { model.phase = .recording }
    #expect(model.microphoneKeyRecoveryNeeded)
    #expect(fixture.writes == 1)
    #expect(!hotKey.isRegistered)
    hotKey.occupied = false
    owner = nil
    await retry.value
    #expect(!model.microphoneKeyRecoveryNeeded)
    #expect(!recovery.needsRecovery)
    #expect(fixture.mapping == "()")
    if timing != .idle {
        if timing == .dictatingWithShortcutCapture { model.endKeyCapture(recorder) }
        #expect(!hotKey.isRegistered)
        model.phase = .idle
    }
    #expect(hotKey.isRegistered)
}

private enum MicrophoneKeyExit: CaseIterable {
    case clean, forced, disabled
}

@Test(arguments: MicrophoneKeyExit.allCases)
@MainActor private func microphoneRemapPreferenceSurvivesRelaunch(exit: MicrophoneKeyExit) throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let store = LocalStore(directory: fixture.directory)
    // The workspace predates the microphone-key preference.
    try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
    var state = SavedState()
    state.settings.pushToTalkTriggers = [.keyboard(.f5)]
    state.settings.shortcut = .f5
    let encoded = try JSONEncoder().encode(state)
    var legacy = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var legacySettings = try #require(legacy["settings"] as? [String: Any])
    legacySettings.removeValue(forKey: "usesInternalMicrophoneKey")
    legacy["settings"] = legacySettings
    try JSONSerialization.data(withJSONObject: legacy).write(to: store.stateURL)
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    do {
        let original = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                                makeTriggerShortcut: triggerFactory(hotKey))
        original.startDictationShortcut()
        #expect(!original.microphoneKeyRemapped)
        original.setMicrophoneKeyRemapped(true)
        #expect(original.microphoneKeyRemapped)
        #expect(try store.load().settings.usesInternalMicrophoneKey)
        switch exit {
        case .clean:
            #expect(original.restoreMicrophoneKey(quitting: true))
            #expect(fixture.mapping == "()")
            #expect(try store.load().settings.usesInternalMicrophoneKey)
        case .forced:
            #expect(fixture.writes == 1)
        case .disabled:
            original.setMicrophoneKeyRemapped(false)
            #expect(fixture.mapping == "()")
            #expect(!((try store.load()).settings.usesInternalMicrophoneKey))
            #expect(original.restoreMicrophoneKey(quitting: true))
        }
    }
    let nextHotKey = TestDictationHotKey()
    nextHotKey.occupied = false
    let relaunched = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                              makeTriggerShortcut: triggerFactory(nextHotKey))
    relaunched.startDictationShortcut()
    #expect(!relaunched.microphoneKeyRecoveryNeeded)
    #expect(relaunched.microphoneKeyRemapped == (exit == .clean))
    #expect(try store.load().settings.usesInternalMicrophoneKey == (exit == .clean))
    #expect(fixture.writes == (exit == .clean ? 3 : 2))
    if exit == .forced {
        #expect(fixture.mapping == "()")
        relaunched.setMicrophoneKeyRemapped(true)
        #expect(relaunched.microphoneKeyRemapped)
        #expect(try store.load().settings.usesInternalMicrophoneKey)
    }
}

@Test @MainActor func enablingTheMicrophoneKeyNeedsAnF5Trigger() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: LocalStore(directory: fixture.directory), startsServices: false,
                         microphoneKeyRemap: fixture.makeRemap(), makeTriggerShortcut: triggerFactory(hotKey))

    // Option Space is not the microphone key's rule, so there is nothing to stand in for.
    model.settings.pushToTalkTriggers = [.keyboard(.optionSpace)]
    model.setMicrophoneKeyRemapped(true)
    #expect(!model.microphoneKeyRemapped)
    #expect(fixture.writes == 0)

    model.settings.pushToTalkTriggers = [.keyboard(.f5)]
    model.setMicrophoneKeyRemapped(true)
    #expect(model.microphoneKeyRemapped)
    #expect(try LocalStore(directory: fixture.directory).load().settings.usesInternalMicrophoneKey)
    #expect(model.restoreMicrophoneKey())
}

@Test @MainActor func changingTheTriggerAwayFromF5RestoresTheMicrophoneKey() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: LocalStore(directory: fixture.directory), startsServices: false,
                         microphoneKeyRemap: fixture.makeRemap(), makeTriggerShortcut: triggerFactory(hotKey))
    model.applyDictationTriggers(pushToTalk: [.keyboard(.f5)], handsFree: [])
    model.setMicrophoneKeyRemapped(true)
    #expect(model.microphoneKeyRemapped)
    try #require(fixture.mapping != "()")

    model.applyDictationTriggers(pushToTalk: [.keyboard(.optionSpace)], handsFree: [])

    #expect(!model.microphoneKeyRemapped)
    #expect(fixture.mapping == "()")
    #expect(!model.settings.usesInternalMicrophoneKey)
    #expect(!model.settings.hasMicrophoneKeyTrigger)
    #expect(try LocalStore(directory: fixture.directory).load().settings.pushToTalkTriggers == [.keyboard(.optionSpace)])
    #expect(!FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("microphone-key-remap.json").path))
}

@Test @MainActor func removingTheF5TriggerRestoresTheMicrophoneKey() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: LocalStore(directory: fixture.directory), startsServices: false,
                         microphoneKeyRemap: fixture.makeRemap(), makeTriggerShortcut: triggerFactory(hotKey))
    model.applyDictationTriggers(pushToTalk: [.keyboard(.f5)], handsFree: [])
    model.setMicrophoneKeyRemapped(true)
    try #require(model.microphoneKeyRemapped)

    model.applyDictationTriggers(pushToTalk: [], handsFree: [])

    #expect(!model.microphoneKeyRemapped)
    #expect(fixture.mapping == "()")
    #expect(!model.settings.usesInternalMicrophoneKey)
    #expect(try LocalStore(directory: fixture.directory).load().settings.pushToTalkTriggers.isEmpty)
}

@Test @MainActor func aFailedRestoreKeepsTheF5TriggerAndTheJournal() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let store = LocalStore(directory: fixture.directory)
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                         makeTriggerShortcut: triggerFactory(hotKey))
    model.applyDictationTriggers(pushToTalk: [.keyboard(.f5)], handsFree: [])
    model.setMicrophoneKeyRemapped(true)
    try #require(model.microphoneKeyRemapped)

    // The keyboard can't be put back, so the trigger that owns the key stays and the journal is kept for next launch.
    fixture.refusesWrite = true
    model.applyDictationTriggers(pushToTalk: [.keyboard(.optionSpace)], handsFree: [])

    #expect(model.settings.pushToTalkTriggers == [.keyboard(.f5)])
    #expect(model.microphoneKeyRecoveryNeeded)
    #expect(model.microphoneKeyError != nil)
    #expect(try store.load().settings.pushToTalkTriggers == [.keyboard(.f5)])
    #expect(FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("microphone-key-remap.json").path))
}

@Test @MainActor func anUnavailableListenerTurnsTheMicrophoneKeyOptionOff() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: LocalStore(directory: fixture.directory), startsServices: false,
                         microphoneKeyRemap: fixture.makeRemap(), makeTriggerShortcut: triggerFactory(hotKey))
    model.settings.pushToTalkTriggers = [.keyboard(.f5)]
    model.startDictationShortcut()
    model.setMicrophoneKeyRemapped(true)
    #expect(model.microphoneKeyRemapped)
    #expect(try LocalStore(directory: fixture.directory).load().settings.usesInternalMicrophoneKey)

    // Another app takes F5, so the trigger can't register and the key can no longer be stood in for.
    hotKey.occupied = true
    model.registerShortcut()

    #expect(!model.microphoneKeyRemapped)
    #expect(!model.settings.usesInternalMicrophoneKey)
    #expect(!model.microphoneKeyOptionEnabled)
    #expect(try !LocalStore(directory: fixture.directory).load().settings.usesInternalMicrophoneKey)
    #expect(!FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("microphone-key-remap.json").path))
}

@Test @MainActor func savedMicrophoneKeyOptionCanBeDisabledWhenF5IsUnavailable() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let store = LocalStore(directory: fixture.directory)
    var state = SavedState()
    state.settings.pushToTalkTriggers = [.keyboard(.f5)]
    state.settings.shortcut = .f5
    state.settings.usesInternalMicrophoneKey = true
    try store.save(state)
    let hotKey = TestDictationHotKey()
    let model = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                         makeTriggerShortcut: triggerFactory(hotKey))
    model.startDictationShortcut()
    #expect(!model.microphoneKeyRemapped)
    #expect(model.microphoneKeyOptionEnabled)
    #expect(model.microphoneKeyError != nil)

    model.setMicrophoneKeyRemapped(false)
    #expect(!model.microphoneKeyOptionEnabled)
    #expect(model.microphoneKeyError == nil)
    #expect(model.settings.pushToTalkTriggers == [.keyboard(.f5)])
    hotKey.occupied = false
    let relaunched = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                              makeTriggerShortcut: triggerFactory(hotKey))
    relaunched.startDictationShortcut()
    #expect(!relaunched.microphoneKeyOptionEnabled)
    #expect(fixture.writes == 0)
}

@Test @MainActor func recoverySurfacesUnavailableF5AndActivationCanRetryIt() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    var owner: MicrophoneKeyRemap? = fixture.makeRemap()
    try owner?.enable()
    let hotKey = TestDictationHotKey()
    let model = AppModel(store: LocalStore(directory: fixture.directory), startsServices: false,
                         microphoneKeyRemap: fixture.makeRemap(), makeTriggerShortcut: triggerFactory(hotKey))
    model.settings.pushToTalkTriggers = [.keyboard(.f5)]
    owner = nil

    #expect(model.retryMicrophoneKeyRecovery())
    #expect(!model.microphoneKeyRecoveryNeeded)
    #expect(model.microphoneKeyError == ShortcutError.unavailable(.f5).localizedDescription)
    model.setMicrophoneKeyRemapped(true)
    #expect(!model.microphoneKeyRemapped)
    #expect(fixture.writes == 2)

    hotKey.occupied = false
    model.setMicrophoneKeyRemapped(true)
    #expect(model.microphoneKeyRemapped)
    #expect(model.microphoneKeyError == nil)
    #expect(model.restoreMicrophoneKey())
}

@Test @MainActor func anUnreadableJournalKeepsTheSettingAndRecoversOnce() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
    let journal = fixture.directory.appendingPathComponent("microphone-key-remap.json")
    try Data("not a journal".utf8).write(to: journal)
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: LocalStore(directory: fixture.directory), startsServices: false,
                         microphoneKeyRemap: fixture.makeRemap(), makeTriggerShortcut: triggerFactory(hotKey))
    model.settings.pushToTalkTriggers = [.keyboard(.f5)]
    model.startDictationShortcut()

    // The damaged file is kept under another name and consumed once, so the key works again afterwards.
    #expect(!model.microphoneKeyRecoveryNeeded)
    #expect(FileManager.default.fileExists(atPath: journal.appendingPathExtension("unreadable").path))
    #expect(!FileManager.default.fileExists(atPath: journal.path))
    #expect(fixture.writes == 0)
    model.setMicrophoneKeyRemapped(true)
    #expect(model.microphoneKeyRemapped)
    #expect(model.restoreMicrophoneKey())
}

@Test(arguments: [false, true])
@MainActor func recoveryKeepsJournalWhenSavingDeactivationFails(relaunch: Bool) throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let store = LocalStore(directory: fixture.directory)
    var state = SavedState()
    state.settings.pushToTalkTriggers = [.keyboard(.f5)]
    state.settings.shortcut = .f5
    state.settings.usesInternalMicrophoneKey = true
    try store.save(state)
    var owner: MicrophoneKeyRemap? = fixture.makeRemap()
    try owner?.enable()
    owner = nil

    let remap = fixture.makeRemap()
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let model = AppModel(store: store, startsServices: false, microphoneKeyRemap: remap,
                         makeTriggerShortcut: triggerFactory(hotKey))
    // Block the atomic workspace replacement after the model loads its saved settings.
    let backup = fixture.directory.appendingPathComponent("workspace-backup.json")
    try FileManager.default.moveItem(at: store.stateURL, to: backup)
    try FileManager.default.createDirectory(at: store.stateURL, withIntermediateDirectories: false)
    model.startDictationShortcut()
    #expect(model.microphoneKeyRecoveryNeeded)
    #expect(model.microphoneKeyError != nil)
    #expect(!model.microphoneKeyRemapped)
    #expect(remap.needsRecovery)
    #expect(fixture.mapping == "()")
    #expect(fixture.writes == 2)

    // An unrelated tool installs the same rule after ours was removed.
    let externalMapping = "({HIDKeyboardModifierMappingSrc = 51539607759; HIDKeyboardModifierMappingDst = 30064771134;})"
    fixture.mapping = externalMapping
    fixture.services = ""
    try FileManager.default.removeItem(at: store.stateURL)
    try FileManager.default.moveItem(at: backup, to: store.stateURL)
    #expect(try store.load().settings.usesInternalMicrophoneKey)
    let recovered: AppModel
    if relaunch {
        recovered = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                             makeTriggerShortcut: triggerFactory(hotKey))
        recovered.startDictationShortcut()
    } else {
        recovered = model
        #expect(recovered.retryMicrophoneKeyRecovery())
    }
    #expect(!recovered.microphoneKeyRecoveryNeeded)
    #expect(!recovered.microphoneKeyRemapped)
    #expect(!remap.needsRecovery)
    #expect(fixture.writes == 2)
    #expect(fixture.mapping == externalMapping)
    #expect(try store.load().settings.usesInternalMicrophoneKey == false)
}

@Test @MainActor func recoveryClearsStoredPreferenceWithoutOverwritingNewerSettings() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let store = LocalStore(directory: fixture.directory)
    var state = SavedState()
    state.settings.pushToTalkTriggers = [.keyboard(.f5)]
    state.settings.shortcut = .f5
    try store.save(state)
    let hotKey = TestDictationHotKey()
    hotKey.occupied = false
    let recovery = AppModel(store: store, startsServices: false, microphoneKeyRemap: fixture.makeRemap(),
                            makeTriggerShortcut: triggerFactory(hotKey))
    #expect(!recovery.settings.usesInternalMicrophoneKey)

    var owner: MicrophoneKeyRemap? = fixture.makeRemap()
    try owner?.enable()
    state.settings.usesInternalMicrophoneKey = true
    state.settings.showInDock = true
    try store.save(state)
    owner = nil

    recovery.startDictationShortcut()
    #expect(!recovery.microphoneKeyRecoveryNeeded)
    #expect(!recovery.microphoneKeyOptionEnabled)
    #expect(fixture.mapping == "()")
    state.settings.usesInternalMicrophoneKey = false
    #expect(try store.load() == state)
}

@Test @MainActor func recoveryRetainsJournalUntilTheOriginalKeyboardIsReadable() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    var first: MicrophoneKeyRemap? = fixture.makeRemap()
    try first?.enable()
    #expect(fixture.writes == 1)
    first = nil

    let recovery = fixture.makeRemap()
    let services = fixture.services
    for incomplete in ["", "Devices:\nBuilt-in keyboard", "Services:\nDevices:"] {
        fixture.services = incomplete
        #expect(throws: MicrophoneKeyRemap.RemapError.self) { try recovery.restore() }
        #expect(recovery.needsRecovery)
        #expect(fixture.writes == 1)
    }
    fixture.services = services
    fixture.refusesWrite = true
    #expect(throws: MicrophoneKeyRemap.RemapError.self) { try recovery.restore() }
    #expect(recovery.needsRecovery)
    fixture.refusesWrite = false
    try recovery.restore()
    #expect(!recovery.needsRecovery)
    #expect(fixture.mapping == "()")
}

@Test @MainActor func recoveryAfterRebootDoesNotWriteToTheNewKeyboardService() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    var first: MicrophoneKeyRemap? = fixture.makeRemap()
    try first?.enable()
    first = nil
    fixture.boot = "new-boot"
    fixture.services = ""
    let recovery = fixture.makeRemap()
    try recovery.restore()
    #expect(!recovery.needsRecovery)
    #expect(fixture.writes == 1)
}

@Test @MainActor func recoveryCannotOverwriteAnotherInstancesActiveRemap() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let owner = fixture.makeRemap()
    try owner.enable()
    let second = fixture.makeRemap()
    #expect(throws: MicrophoneKeyRemap.RemapError.inUse) { try second.restore() }
    #expect(second.needsRecovery)
    #expect(fixture.writes == 1)
    try owner.restore()
    #expect(!second.needsRecovery)
    #expect(fixture.writes == 2)
}

@Test @MainActor func remapWriterInheritsTheLockedFileAsStandardInput() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("lock")
    try Data("writer-lock\n".utf8).write(to: file)
    let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    try #require(descriptor > STDERR_FILENO)
    defer { close(descriptor) }
    try #require(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
    // Read the marker through the inherited FD. /dev/fd paths don't support test -ef on macOS.
    try MicrophoneKeyRemap.runLockedWriter("/bin/sh",
                                          arguments: ["-c", "IFS= read -r marker && test \"$marker\" = writer-lock"],
                                          lock: descriptor)
}

@Test @MainActor func anUnreadableJournalIsClearedWithoutBlockingTheShortcut() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
    let journal = fixture.directory.appendingPathComponent("microphone-key-remap.json")
    try Data("not a journal".utf8).write(to: journal)
    let remap = fixture.makeRemap()
    #expect(remap.needsRecovery)

    try remap.restore()

    #expect(!remap.needsRecovery)
    #expect(fixture.writes == 0)
    #expect(FileManager.default.fileExists(atPath: journal.appendingPathExtension("unreadable").path))
}

@Test @MainActor func anUnreadableJournalStillRemovesOnlyOurRule() throws {
    let fixture = RemapFixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
    try Data("{\"boot\":".utf8).write(to: fixture.directory.appendingPathComponent("microphone-key-remap.json"))
    fixture.mapping = "({HIDKeyboardModifierMappingSrc = 51539607759; HIDKeyboardModifierMappingDst = 30064771134;})"
    let remap = fixture.makeRemap()

    try remap.restore()

    #expect(!remap.needsRecovery)
    #expect(fixture.mapping == "()")
    #expect(fixture.writes == 1)
}
