import AVFoundation
import Foundation
import os
import Testing
@testable import BetterWisprCore

@Test func theHardStopComesFromFramesAtTheActualSampleRateAndStaysUnderTheOverflow() {
    #expect(DictationLimits.maximumFrames < AVAudioFramePosition(UInt32.max))
    #expect(DictationLimits.maximumDuration(sampleRate: 48_000) == 89_128.96)
    #expect(DictationLimits.maximumDuration(sampleRate: 96_000) == 44_564.48)
    #expect(DictationLimits.maximumDuration(sampleRate: 16_000) == 267_386.88)
}

@Test func remindersCountWholeHours() {
    #expect(DictationLimits.reminderHour(after: 3599) == 0)
    #expect(DictationLimits.reminderHour(after: 3600) == 1)
    #expect(DictationLimits.reminderHour(after: 3 * 3600 + 5) == 3)
}

@Test func onlyLongDictationsAskAndOnlyWhenTheyLeaveTheMacOrPaste() {
    let long = DictationLimits.confirmationDuration
    #expect(DictationLimits.asksBeforeSending(duration: long, isOnDevice: false))
    #expect(!DictationLimits.asksBeforeSending(duration: long - 1, isOnDevice: false))
    #expect(!DictationLimits.asksBeforeSending(duration: long, isOnDevice: true))
    #expect(DictationLimits.asksBeforePasting(duration: long, autoPaste: true))
    #expect(!DictationLimits.asksBeforePasting(duration: long - 1, autoPaste: true))
    #expect(!DictationLimits.asksBeforePasting(duration: long, autoPaste: false))
}

@Test func theWriterStopsAtItsFrameLimitAndKeepsWhatItCaptured() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("limit.caf")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
    buffer.frameLength = 4_800
    buffer.floatChannelData?[0].update(repeating: 0.5, count: 4_800)
    let writer = try RecordingWriter(url: url, format: format, threshold: 0.002, frameLimit: 9_600)

    #expect(!writer.write(buffer).isEmpty)
    #expect(!writer.reachedFrameLimit)
    #expect(!writer.write(buffer).isEmpty)
    #expect(writer.reachedFrameLimit)
    #expect(writer.write(buffer).isEmpty)

    let result = writer.finish()
    #expect(result.duration == 0.2)
    #expect(result.hasSpeech)
    #expect(result.error == nil)
    #expect(try AVAudioFile(forReading: url).length == 9_600)
}

@Test @MainActor func theStartupSweepRemovesOnlyOldAbandonedRecordings() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()
    func file(_ name: String, age: TimeInterval) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("audio".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }
    let day: TimeInterval = 24 * 3600
    let abandoned = try file("betterwispr-\(UUID().uuidString).caf", age: day + 60)
    let kept = [
        try file("betterwispr-\(UUID().uuidString).caf", age: day - 60),
        try file("betterwispr-warm-up-noise.caf", age: day * 2),
        try file("betterwispr-warm-up-\(UUID().uuidString).caf", age: day * 2),
        try file("betterwispr-meeting-\(UUID().uuidString).caf", age: day * 2),
        try file("betterwispr-\(UUID().uuidString).wav", age: day * 2),
    ]

    AudioRecorder.removeLeftovers(in: folder, now: now)

    #expect(!FileManager.default.fileExists(atPath: abandoned.path))
    for url in kept { #expect(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent)") }
}

@Test func voiceLevelBatcherPassesShortRecordingsThroughBatchesLongOnesAndNeverHoldsTheLimit() {
    let batcher = VoiceLevelBatcher(startedAt: 0, extendedThreshold: 300)

    let first = batcher.push(loudness: [0.1], duration: 0.02, endTime: 0.02, uptime: 0.02, atLimit: false)
    #expect(first?.loudness == [0.1])

    #expect(batcher.push(loudness: [0.2], duration: 0.02, endTime: 0.04, uptime: 0.04, atLimit: false)?.loudness == [0.2])
    #expect(batcher.push(loudness: [0.3], duration: 0.02, endTime: 0.06, uptime: 0.06, atLimit: false)?.loudness == [0.3])

    #expect(batcher.push(loudness: [0.5], duration: 0.02, endTime: 300.1, uptime: 300.1, atLimit: false) != nil)
    #expect(batcher.push(loudness: [0.6], duration: 0.02, endTime: 300.3, uptime: 300.3, atLimit: false) == nil)
    let extended = batcher.push(loudness: [0.7], duration: 0.02, endTime: 300.6, uptime: 300.6, atLimit: false)
    #expect(extended?.loudness == [0.6, 0.7])
    #expect(abs((extended?.duration ?? 0) - 0.04) < 0.0001)
    #expect(batcher.push(loudness: [], duration: 0.02, endTime: 301.2, uptime: 301.2, atLimit: false)?.loudness == [])

    #expect(batcher.push(loudness: [0.8], duration: 0.02, endTime: 301.22, uptime: 301.22, atLimit: false) == nil)
    #expect(batcher.push(loudness: [], duration: 0.02, endTime: 301.24, uptime: 301.24, atLimit: true)?.loudness == [0.8])
}

@Test func configurableDurationLimitsStayBoundedUnderFrameOverflow() throws {
    #expect(DictationLimits.defaultMaximumDuration == 30 * 60)
    #expect(DictationLimits.frameLimit(for: 30 * 60, sampleRate: 48_000) == 86_400_000)
    #expect(DictationLimits.frameLimit(for: 100_000, sampleRate: 48_000) == DictationLimits.maximumFrames)
    #expect(DictationLimits.frameLimit(for: nil, sampleRate: 48_000) == DictationLimits.maximumFrames)
    #expect(DictationLimits.frameLimit(for: 0, sampleRate: 48_000) == DictationLimits.maximumFrames)

    let defaults = AppSettings()
    #expect(defaults.maximumRecordingDuration == .thirtyMinutes)

    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) as? [String: Any])
    json["maximumRecordingDuration"] = nil
    var decoded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded.maximumRecordingDuration == .thirtyMinutes)

    json["maximumRecordingDuration"] = 999
    decoded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded.maximumRecordingDuration == .thirtyMinutes)

    json["maximumRecordingDuration"] = 60
    decoded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded.maximumRecordingDuration == .oneHour)
}

@Test func liveSampleTapStopsDeliveringOnceSampleLimitIsCrossedOrStopped() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
    buffer.frameLength = 960
    buffer.floatChannelData?[0].update(repeating: 0.25, count: 960)

    let delivered = OSAllocatedUnfairLock(initialState: [[Float]]())
    let tap = LiveSampleTap(maximumSamples: 500) { samples in
        delivered.withLock { $0.append(samples) }
    }

    tap.receive(buffer)
    #expect(!tap.isStopped)
    tap.receive(buffer)
    #expect(tap.isStopped)
    tap.receive(buffer)
    tap.receive(buffer)

    let chunks = delivered.withLock { $0 }
    #expect(chunks.count == 2)
    #expect(chunks.reduce(0) { $0 + $1.count } > 500)

    let manualDelivered = OSAllocatedUnfairLock(initialState: 0)
    let manualTap = LiveSampleTap(maximumSamples: 10_000) { samples in
        manualDelivered.withLock { $0 += samples.count }
    }
    manualTap.stop()
    #expect(manualTap.isStopped)
    manualTap.receive(buffer)
    #expect(manualDelivered.withLock { $0 } == 0)
}
