import Testing
@testable import BetterWisprCore

@Test func diffMarksWordsCleanupRemovedAndIgnoresCaseAndPunctuation() {
    let changes = TranscriptDiff.changes(from: "okay so how does it work like", to: "Okay, how does it work?")
    #expect(changes == [.same("okay"), .removed("so"), .same("how"), .same("does"), .same("it"), .same("work"), .removed("like")])
}

@Test func diffMarksAddedAndReplacedWords() {
    #expect(TranscriptDiff.changes(from: "send it", to: "send it now") == [.same("send"), .same("it"), .added("now")])
    #expect(TranscriptDiff.changes(from: "call bob later", to: "call Rob later")
            == [.same("call"), .removed("bob"), .added("Rob"), .same("later")])
}

@Test func diffOfIdenticalOrEmptyTextHasNoChanges() {
    #expect(TranscriptDiff.changes(from: "Hello there", to: "Hello there") == [.same("Hello"), .same("there")])
    #expect(TranscriptDiff.changes(from: "", to: "") == [])
    #expect(TranscriptDiff.changes(from: "", to: "Hi") == [.added("Hi")])
}

@Test func diffGivesUpWhenTheChangedMiddleIsTooLong() {
    let original = (0..<50).map { "a\($0)" }.joined(separator: " ")
    let text = (0..<50).map { "b\($0)" }.joined(separator: " ")
    #expect(TranscriptDiff.changes(from: original, to: text, limit: 100) == nil)
    #expect(TranscriptDiff.changes(from: "x " + original + " y", to: "x " + original + " y", limit: 1) != nil)
}
