import AppKit
import SwiftUI
import Testing
@testable import BetterWispr

@Test @MainActor func aWrappedSentenceKeepsItsWordsInOrderAndInsideItsWidth() {
    let widths: [CGFloat] = [40, 60, 30, 90, 20, 50]
    let flow = WordFlow(spacing: 5)
    let lines = flow.lines(of: widths.map { CGSize(width: $0, height: 20) }, in: 110)

    #expect(lines.flatMap(\.indices) == Array(widths.indices))
    #expect(lines.count == 4)
    #expect(lines.allSatisfy { $0.width <= 110 })
}

@Test @MainActor func aSentenceWiderThanItsSpaceStillGetsOneLinePerWord() {
    let lines = WordFlow(spacing: 5).lines(of: [CGSize(width: 200, height: 20), CGSize(width: 30, height: 20)], in: 100)

    #expect(lines.map(\.indices) == [0..<1, 1..<2])
}

@Test @MainActor func aButtonKeepsItsWidthWhenItsLabelChanges() {
    let states = [("Start Dictation", "mic.fill"), ("Finish", "stop.fill")]
    let widths = states.indices.map { NSHostingView(rootView: SteadyLabel(states: states, current: $0)).fittingSize.width }

    #expect(widths[0] > 0)
    #expect(widths[0] == widths[1])
}
