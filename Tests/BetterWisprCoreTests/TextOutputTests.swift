import AppKit
import ApplicationServices
import Testing
@testable import BetterWisprCore

@MainActor
@Test func automaticPasteRefusesChangedOrLostFocusWithinTheSameApp() {
    let original = AXUIElementCreateApplication(1)
    let other = AXUIElementCreateApplication(2)
    #expect(FocusedAppIntegration.focusMatches(original, current: AXUIElementCreateApplication(1)))
    #expect(!FocusedAppIntegration.focusMatches(original, current: other))
    #expect(!FocusedAppIntegration.focusMatches(original, current: nil))
    #expect(FocusedAppIntegration.focusMatches(nil, current: other))
    #expect(FocusedAppIntegration.focusMatches(nil, current: nil))
}

@MainActor
@Test func destinationMatchingChecksAppWindowAndField() {
    let fieldA = AXUIElementCreateApplication(1)
    let fieldB = AXUIElementCreateApplication(2)
    let windowA = AXUIElementCreateApplication(10)
    let windowB = AXUIElementCreateApplication(20)

    #expect(!FocusedAppIntegration.destinationMatches(isFrontmost: false, expectedFocus: fieldA, currentFocus: fieldA, expectedWindow: windowA, currentWindow: windowA))
    #expect(FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: fieldA, currentFocus: AXUIElementCreateApplication(1), expectedWindow: windowA, currentWindow: AXUIElementCreateApplication(10)))
    #expect(FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: fieldA, currentFocus: AXUIElementCreateApplication(1), expectedWindow: windowA, currentWindow: nil))
    #expect(!FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: fieldA, currentFocus: AXUIElementCreateApplication(1), expectedWindow: windowA, currentWindow: windowB))
    #expect(!FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: fieldA, currentFocus: fieldB, expectedWindow: windowA, currentWindow: windowA))
    #expect(!FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: fieldA, currentFocus: nil, expectedWindow: windowA, currentWindow: windowA))

    #expect(FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: nil, currentFocus: nil, expectedWindow: windowA, currentWindow: AXUIElementCreateApplication(10)))
    #expect(!FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: nil, currentFocus: nil, expectedWindow: windowA, currentWindow: windowB))
    #expect(!FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: nil, currentFocus: nil, expectedWindow: windowA, currentWindow: nil))
    #expect(FocusedAppIntegration.destinationMatches(isFrontmost: true, expectedFocus: nil, currentFocus: nil, expectedWindow: nil, currentWindow: nil))
}

@MainActor
@Test func focusRestorationRunsOnlyWhenAnotherAppOrWindowIsFocused() {
    let windowA = AXUIElementCreateApplication(10)
    let windowB = AXUIElementCreateApplication(20)

    #expect(FocusedAppIntegration.shouldRestoreFocus(isFrontmost: false, expectedWindow: nil, currentWindow: nil))
    #expect(FocusedAppIntegration.shouldRestoreFocus(isFrontmost: false, expectedWindow: windowA, currentWindow: windowA))
    #expect(FocusedAppIntegration.shouldRestoreFocus(isFrontmost: true, expectedWindow: windowA, currentWindow: windowB))
    #expect(FocusedAppIntegration.shouldRestoreFocus(isFrontmost: true, expectedWindow: windowA, currentWindow: nil))
    #expect(!FocusedAppIntegration.shouldRestoreFocus(isFrontmost: true, expectedWindow: windowA, currentWindow: AXUIElementCreateApplication(10)))
    #expect(!FocusedAppIntegration.shouldRestoreFocus(isFrontmost: true, expectedWindow: nil, currentWindow: windowB))
}

@MainActor
@Test func focusRestorationNeedsARecordedDestinationToConfirm() {
    let field = AXUIElementCreateApplication(1)
    let window = AXUIElementCreateApplication(10)

    #expect(FocusedAppIntegration.hasRecordedDestination(expectedFocus: field, expectedWindow: window))
    #expect(FocusedAppIntegration.hasRecordedDestination(expectedFocus: field, expectedWindow: nil))
    #expect(FocusedAppIntegration.hasRecordedDestination(expectedFocus: nil, expectedWindow: window))
    #expect(!FocusedAppIntegration.hasRecordedDestination(expectedFocus: nil, expectedWindow: nil))
}

@MainActor
@Test func waitForDestinationActivatesRetriesAndConfirmsAfterSettle() async {
    var activations = 0
    var ready = false
    let restored = await FocusedAppIntegration.waitForDestination(
        timeout: .milliseconds(400),
        pollInterval: .milliseconds(10),
        reissueInterval: .milliseconds(25),
        settleDelay: .milliseconds(15),
        activate: {
            activations += 1
            if activations >= 2 { ready = true }
        },
        isReady: { ready }
    )
    #expect(restored)
    #expect(activations >= 2)
}

@MainActor
@Test func waitForDestinationRefusesOnTimeoutTerminationCancellationOrLostFocusDuringSettle() async {
    let timedOut = await FocusedAppIntegration.waitForDestination(
        timeout: .milliseconds(40),
        pollInterval: .milliseconds(10),
        reissueInterval: .milliseconds(25),
        settleDelay: .zero,
        activate: {},
        isReady: { false }
    )
    #expect(!timedOut)

    var checks = 0
    let terminated = await FocusedAppIntegration.waitForDestination(
        timeout: .milliseconds(300),
        pollInterval: .milliseconds(10),
        reissueInterval: .milliseconds(50),
        settleDelay: .zero,
        activate: {},
        isReady: { false },
        isAlive: {
            checks += 1
            return checks < 3
        }
    )
    #expect(!terminated)
    #expect(checks == 3)

    var readyChecks = 0
    let lostDuringSettle = await FocusedAppIntegration.waitForDestination(
        timeout: .milliseconds(200),
        pollInterval: .milliseconds(10),
        reissueInterval: .milliseconds(50),
        settleDelay: .milliseconds(15),
        activate: {},
        isReady: {
            readyChecks += 1
            return readyChecks == 1
        }
    )
    #expect(!lostDuringSettle)

    let task = Task { @MainActor in
        await FocusedAppIntegration.waitForDestination(
            timeout: .seconds(5),
            pollInterval: .milliseconds(20),
            reissueInterval: .milliseconds(100),
            settleDelay: .zero,
            activate: {},
            isReady: { false }
        )
    }
    try? await Task.sleep(for: .milliseconds(30))
    task.cancel()
    #expect(await !task.value)
}

@MainActor
@Test func sendWindowMatchingGuardsWindowChanges() {
    let field = AXUIElementCreateApplication(1)
    let windowA = AXUIElementCreateApplication(10)
    let windowB = AXUIElementCreateApplication(20)

    #expect(FocusedAppIntegration.sendWindowMatches(expectedFocus: field, expectedWindow: windowA, currentWindow: AXUIElementCreateApplication(10)))
    #expect(FocusedAppIntegration.sendWindowMatches(expectedFocus: field, expectedWindow: windowA, currentWindow: nil))
    #expect(!FocusedAppIntegration.sendWindowMatches(expectedFocus: field, expectedWindow: windowA, currentWindow: windowB))
    #expect(FocusedAppIntegration.sendWindowMatches(expectedFocus: nil, expectedWindow: windowA, currentWindow: AXUIElementCreateApplication(10)))
    #expect(!FocusedAppIntegration.sendWindowMatches(expectedFocus: nil, expectedWindow: windowA, currentWindow: windowB))
    #expect(!FocusedAppIntegration.sendWindowMatches(expectedFocus: nil, expectedWindow: windowA, currentWindow: nil))
}

@MainActor
@Test func successiveDictationsPreserveANewerClipboardCopy() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    pasteboard.setString("Before dictation", forType: .string)
    let original = FocusedAppIntegration.clipboardItems(pasteboard, pending: nil)
    pasteboard.clearContents()
    pasteboard.setString("First dictation", forType: .string)
    let pending = (items: original, changeCount: pasteboard.changeCount)
    #expect(FocusedAppIntegration.clipboardItems(pasteboard, pending: pending).first?.string(forType: .string) == "Before dictation")

    pasteboard.clearContents()
    pasteboard.setString("Copied by the user", forType: .string)
    let next = FocusedAppIntegration.clipboardItems(pasteboard, pending: pending)
    #expect(next.first?.string(forType: .string) == "Copied by the user")
}

@MainActor
@Test func clipboardSnapshotKeepsRichRepresentationsAndAnEmptyClipboard() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    #expect(FocusedAppIntegration.clipboardItems(pasteboard, pending: nil).isEmpty)
    let item = NSPasteboardItem()
    item.setString("Hello", forType: .string)
    let rich = Data("{\\rtf1 Hello}".utf8)
    item.setData(rich, forType: .rtf)
    pasteboard.writeObjects([item])
    let snapshot = FocusedAppIntegration.clipboardItems(pasteboard, pending: nil)
    pasteboard.clearContents()
    #expect(snapshot.first?.string(forType: .string) == "Hello")
    #expect(snapshot.first?.data(forType: .rtf) == rich)
}
