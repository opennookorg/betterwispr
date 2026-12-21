import AVFoundation
import Foundation

/// When a long dictation is stopped, when it reminds the user it is still running, and when it needs their approval.
public enum DictationLimits {
    /// Just under 2^32 frames, which WhisperKit's `AVAudioFrameCount` conversions can't read; the margin leaves room for buffers still in flight.
    public static let maximumFrames: AVAudioFramePosition = (1 << 32) - (1 << 24)
    /// Default safety cap so a forgotten toggle dictation stops and transcribes rather than writing audio overnight.
    public static let defaultMaximumDuration: TimeInterval = 30 * 60
    /// Elapsed time after which recording UI and level updates throttle down to reduce MainActor and GPU churn.
    public static let extendedRecordingDuration: TimeInterval = 5 * 60
    /// Time between waveform frames past `extendedRecordingDuration`: a trace still moving at 30 frames a second.
    public static let extendedFrameInterval: TimeInterval = 1.0 / 30
    /// Well past a normal dictation yet soon enough to catch a forgotten toggle; it repeats because the reminder is brief.
    public static let reminderInterval: TimeInterval = 3600
    /// The old hard limit, so anything shorter behaves as dictation always has.
    public static let confirmationDuration: TimeInterval = 10 * 60

    public static func maximumDuration(sampleRate: Double) -> TimeInterval {
        Double(maximumFrames) / sampleRate
    }

    /// Frame limit for `duration` at `sampleRate`, always capped below `maximumFrames` so `AVAudioFrameCount` never overflows.
    public static func frameLimit(for duration: TimeInterval?, sampleRate: Double) -> AVAudioFramePosition {
        guard let duration, duration.isFinite, duration > 0, sampleRate.isFinite, sampleRate > 0 else { return maximumFrames }
        let frames = (duration * sampleRate).rounded(.down)
        guard frames < Double(maximumFrames) else { return maximumFrames }
        return max(1, AVAudioFramePosition(frames))
    }

    /// The number of whole reminder intervals a recording of this length has passed.
    public static func reminderHour(after duration: TimeInterval) -> Int {
        Int(duration / reminderInterval)
    }

    public static func asksBeforeSending(duration: TimeInterval, isOnDevice: Bool) -> Bool {
        !isOnDevice && duration >= confirmationDuration
    }

    public static func asksBeforePasting(duration: TimeInterval, autoPaste: Bool) -> Bool {
        autoPaste && duration >= confirmationDuration
    }
}
