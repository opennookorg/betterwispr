import CoreAudio
import Foundation
import os

@available(macOS 14.2, *)
@MainActor
protocol DuckingTap: AnyObject {
    func begin(targetGain: Float) async throws
    func setTargetGain(_ gain: Float)
    func stop()
}

@available(macOS 14.2, *)
final class SystemAudioDuckTap: DuckingTap {
    nonisolated static let minimumGain: Float = 0.001
    nonisolated static let fadeDownTau: Double = 0.055
    nonisolated static let fadeUpTau: Double = 0.095
    static let settleDelay: Duration = .milliseconds(25)

    struct GainRamp: Sendable {
        var gain: Float = 1
        var intermediateLog: Float = 0
        var currentLog: Float = 0

        mutating func advance(toward targetGain: Float, downAlpha: Float, upAlpha: Float) -> Float {
            let clampedTarget = SystemAudioDuckTap.clampGain(targetGain)
            let targetLog = log(max(clampedTarget, SystemAudioDuckTap.minimumGain))
            let alpha = targetLog < intermediateLog ? downAlpha : upAlpha
            guard alpha > 0, alpha < 1 else {
                currentLog = targetLog
                intermediateLog = targetLog
                gain = clampedTarget
                return clampedTarget
            }
            intermediateLog += (targetLog - intermediateLog) * alpha
            currentLog += (intermediateLog - currentLog) * alpha
            if abs(currentLog - targetLog) < 0.0005 && abs(intermediateLog - targetLog) < 0.0005 {
                currentLog = targetLog
                intermediateLog = targetLog
                gain = clampedTarget
            } else {
                gain = exp(currentLog)
            }
            return gain
        }
    }

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var outputDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var starting = false
    private var rebuildOnStart = false
    private var outputListener: AudioObjectPropertyListenerBlock?
    private let queue = DispatchQueue(label: "org.betterwispr.music-duck", qos: .userInitiated)
    private let gainState = OSAllocatedUnfairLock(initialState: GainState())

    private struct GainState: Sendable {
        var target: Float = 1
        var downAlpha: Float = 0
        var upAlpha: Float = 0
    }

    func begin(targetGain: Float) async throws {
        starting = true
        rebuildOnStart = false
        var started = false
        defer {
            starting = false
            if started, rebuildOnStart {
                rebuildOnStart = false
                Task { @MainActor in await self.rebuildForOutputDeviceChange() }
            }
        }
        let outputID = try Self.defaultOutputDevice()
        let outputUID = try Self.deviceUID(outputID)
        let outputFormat = try Self.streamFormat(outputID, scope: kAudioDevicePropertyScopeOutput, step: L10n.tr("read the output audio format"))
        try Self.requireFloat32PCM(outputFormat, step: L10n.tr("read the output audio format"))
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: SystemAudioTap.ownProcess().map { [$0] } ?? [])
        description.name = "BetterWispr Music Mode Tap"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        try Self.check(AudioHardwareCreateProcessTap(description, &tapID), tapID, L10n.tr("create the system audio tap"))
        do {
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "BetterWispr Music Mode Audio",
                kAudioAggregateDeviceUIDKey: "org.betterwispr.music-duck.\(UUID().uuidString)",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceClockDeviceKey: outputUID,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
                kAudioAggregateDeviceTapAutoStartKey: false,
            ]
            try Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), aggregateID, L10n.tr("create the system audio device"))
            let tapFormat = try await self.tapFormat()
            try Self.requireFloat32PCM(tapFormat, step: L10n.tr("read the system audio format"))
            let sampleRate = max(outputFormat.mSampleRate > 0 ? outputFormat.mSampleRate : tapFormat.mSampleRate, 1)
            let downAlpha = Self.smoothingAlpha(sampleRate: sampleRate, tau: Self.fadeDownTau)
            let upAlpha = Self.smoothingAlpha(sampleRate: sampleRate, tau: Self.fadeUpTau)
            gainState.withLock {
                $0.target = 1
                $0.downAlpha = downAlpha
                $0.upAlpha = upAlpha
            }
            outputDeviceID = outputID
            let procBlock = Self.makeIOProc(state: gainState, downAlpha: downAlpha, upAlpha: upAlpha)
            let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue, procBlock)
            guard status == noErr, procID != nil else {
                throw SystemAudioError(step: L10n.tr("listen to system audio"), status: status)
            }
            installOutputListener()
            let startStatus = await Self.startDevice(aggregateID, procID)
            try Self.check(startStatus, aggregateID, L10n.tr("start system audio"))
            try? await Task.sleep(for: Self.settleDelay)
            guard outputDeviceID != kAudioObjectUnknown else { return }
            setTargetGain(targetGain)
            started = true
        } catch {
            stop()
            throw error
        }
    }

    func setTargetGain(_ gain: Float) {
        let clamped = Self.clampGain(gain)
        gainState.withLock { $0.target = clamped }
    }

    func stop() {
        rebuildOnStart = false
        removeOutputListener()
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        outputDeviceID = AudioObjectID(kAudioObjectUnknown)
    }

    private func installOutputListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block = Self.makeOutputListener { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.rebuildForOutputDeviceChange()
            }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block) == noErr {
            outputListener = block
        }
    }

    /// Records a change seen while starting, or moves the installed tap to the current default output device.
    private func rebuildForOutputDeviceChange() async {
        guard !starting else {
            rebuildOnStart = true
            return
        }
        guard aggregateID != kAudioObjectUnknown else { return }
        let latest = (try? Self.defaultOutputDevice()) ?? AudioObjectID(kAudioObjectUnknown)
        guard latest != kAudioObjectUnknown, latest != outputDeviceID else { return }
        let target = gainState.withLock { $0.target }
        stop()
        try? await begin(targetGain: target)
    }

    private nonisolated static func makeIOProc(state: OSAllocatedUnfairLock<GainState>,
                                               downAlpha: Float, upAlpha: Float) -> AudioDeviceIOBlock {
        var ramp = GainRamp()
        var cachedTarget: Float = 1
        var cachedDown = downAlpha
        var cachedUp = upAlpha
        return { _, input, _, output, _ in
            if let snapshot = state.withLockIfAvailable({ $0 }) {
                cachedTarget = snapshot.target
                cachedDown = snapshot.downAlpha
                cachedUp = snapshot.upAlpha
            }
            scaleAudio(from: input, to: output, ramp: &ramp, targetGain: cachedTarget, downAlpha: cachedDown, upAlpha: cachedUp)
        }
    }

    private nonisolated static func makeOutputListener(_ handler: @escaping @Sendable () -> Void) -> AudioObjectPropertyListenerBlock {
        { _, _ in handler() }
    }

    private nonisolated static func startDevice(_ device: AudioObjectID, _ proc: AudioDeviceIOProcID?) async -> OSStatus {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: AudioDeviceStart(device, proc)) }
        }
    }

    private func removeOutputListener() {
        guard let outputListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, outputListener)
        self.outputListener = nil
    }

    private func tapFormat() async throws -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var status = noErr
        for _ in 0..<5 {
            var format = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format)
            if status == noErr, format.mSampleRate > 0, format.mChannelsPerFrame > 0 { return format }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw SystemAudioError(step: L10n.tr("read the system audio format"), status: status)
    }

    private static func defaultOutputDevice() throws -> AudioObjectID {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        try check(status, deviceID, L10n.tr("find the output audio device"))
        return deviceID
    }

    private static func deviceUID(_ deviceID: AudioObjectID) throws -> String {
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid)
        guard status == noErr, let value = uid?.takeRetainedValue() as String?, !value.isEmpty else {
            throw SystemAudioError(step: L10n.tr("read the output audio device"), status: status)
        }
        return value
    }

    private static func streamFormat(_ deviceID: AudioObjectID, scope: AudioObjectPropertyScope, step: String) throws -> AudioStreamBasicDescription {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &format)
        guard status == noErr else { throw SystemAudioError(step: step, status: status) }
        return format
    }

    private static func requireFloat32PCM(_ format: AudioStreamBasicDescription, step: String) throws {
        guard format.mFormatID == kAudioFormatLinearPCM,
              (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
              format.mBitsPerChannel == 32 else {
            throw SystemAudioError(step: step, status: kAudioHardwareUnsupportedOperationError)
        }
    }

    private static func check(_ status: OSStatus, _ object: AudioObjectID, _ step: String) throws {
        guard status == noErr, object != kAudioObjectUnknown else { throw SystemAudioError(step: step, status: status) }
    }

    nonisolated static func clampGain(_ gain: Float) -> Float {
        min(max(gain, 0), 1)
    }

    nonisolated static func smoothingAlpha(sampleRate: Double, tau: Double) -> Float {
        guard sampleRate > 0, tau > 0 else { return 1 }
        return Float(1 - exp(-1 / (sampleRate * tau)))
    }

    nonisolated static func scaleAudio(from input: UnsafePointer<AudioBufferList>?, to output: UnsafeMutablePointer<AudioBufferList>,
                                       ramp: inout GainRamp, targetGain: Float, downAlpha: Float, upAlpha: Float) {
        let outBuffers = UnsafeMutableAudioBufferListPointer(output)
        let outChannels = outBuffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard let input, outChannels > 0 else {
            zero(outBuffers)
            return
        }
        let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let inChannels = inBuffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard inChannels > 0 else {
            zero(outBuffers)
            return
        }
        let inFrames = minimumFrames(inBuffers)
        let outFrames = minimumFrames(outBuffers)
        let frames = min(inFrames, outFrames)
        guard frames > 0 else {
            zero(outBuffers)
            return
        }
        if outBuffers.allSatisfy({ $0.mNumberChannels == 1 }) && inBuffers.allSatisfy({ $0.mNumberChannels == 1 }) {
            for frame in 0..<frames {
                let current = ramp.advance(toward: targetGain, downAlpha: downAlpha, upAlpha: upAlpha)
                for channel in 0..<outChannels {
                    guard let dst = outBuffers[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
                    if channel < inChannels, let src = inBuffers[channel].mData?.assumingMemoryBound(to: Float.self) {
                        dst[frame] = src[frame] * current
                    } else {
                        dst[frame] = 0
                    }
                }
            }
        } else if outBuffers.count == 1 && inBuffers.count == 1,
                  let src = inBuffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let dst = outBuffers[0].mData?.assumingMemoryBound(to: Float.self) {
            for frame in 0..<frames {
                let current = ramp.advance(toward: targetGain, downAlpha: downAlpha, upAlpha: upAlpha)
                let inBase = frame * inChannels
                let outBase = frame * outChannels
                for channel in 0..<outChannels {
                    dst[outBase + channel] = channel < inChannels ? src[inBase + channel] * current : 0
                }
            }
        } else {
            for frame in 0..<frames {
                let current = ramp.advance(toward: targetGain, downAlpha: downAlpha, upAlpha: upAlpha)
                var outOffset = 0
                for outBuffer in outBuffers {
                    let channels = Int(outBuffer.mNumberChannels)
                    guard let dst = outBuffer.mData?.assumingMemoryBound(to: Float.self) else {
                        outOffset += channels
                        continue
                    }
                    for localChannel in 0..<channels {
                        dst[frame * channels + localChannel] = sample(inBuffers, frame: frame, channel: outOffset + localChannel) * current
                    }
                    outOffset += channels
                }
            }
        }
        if frames < outFrames { zeroTrailing(outBuffers, fromFrame: frames) }
    }

    private nonisolated static func minimumFrames(_ buffers: UnsafeMutableAudioBufferListPointer) -> Int {
        let floatSize = MemoryLayout<Float>.size
        var minimum = Int.max
        for buffer in buffers {
            guard buffer.mData != nil, buffer.mNumberChannels > 0 else { continue }
            minimum = min(minimum, Int(buffer.mDataByteSize) / (Int(buffer.mNumberChannels) * floatSize))
        }
        return minimum == Int.max ? 0 : minimum
    }

    private nonisolated static func sample(_ buffers: UnsafeMutableAudioBufferListPointer, frame: Int, channel: Int) -> Float {
        var offset = 0
        for buffer in buffers {
            let channels = Int(buffer.mNumberChannels)
            if channel < offset + channels {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return 0 }
                return data[frame * channels + (channel - offset)]
            }
            offset += channels
        }
        return 0
    }

    private nonisolated static func zero(_ buffers: UnsafeMutableAudioBufferListPointer) {
        for buffer in buffers {
            guard let data = buffer.mData, buffer.mDataByteSize > 0 else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
        }
    }

    private nonisolated static func zeroTrailing(_ buffers: UnsafeMutableAudioBufferListPointer, fromFrame frame: Int) {
        let floatSize = MemoryLayout<Float>.size
        for buffer in buffers {
            let channels = Int(buffer.mNumberChannels)
            let byteOffset = frame * channels * floatSize
            let totalBytes = Int(buffer.mDataByteSize)
            guard let data = buffer.mData, byteOffset < totalBytes else { continue }
            memset(data.advanced(by: byteOffset), 0, totalBytes - byteOffset)
        }
    }
}

/// Lowers every other app's output through a private process tap, without touching the output device's volume or mute.
@available(macOS 14.2, *)
@MainActor
public final class SystemAudioDuck: Sendable {
    private let makeTap: @MainActor () -> any DuckingTap
    private let restoreDelay: Duration
    private var tap: (any DuckingTap)?
    private var wanted = false
    private var targetGain: Float = 0.3
    private(set) var starting: Task<Void, Never>?
    private(set) var restoring: Task<Void, Never>?

    public convenience init() {
        self.init(restoreDelay: .milliseconds(650), makeTap: { SystemAudioDuckTap() })
    }

    init(restoreDelay: Duration, makeTap: @escaping @MainActor () -> any DuckingTap) {
        self.restoreDelay = restoreDelay
        self.makeTap = makeTap
    }

    /// Lowers other apps' audio to `gain` without blocking on the IO thread; reuses an active or restoring tap.
    public func duck(to gain: Float, onFailure: @escaping @MainActor @Sendable (any Error) -> Void) {
        wanted = true
        targetGain = SystemAudioDuckTap.clampGain(gain)
        restoring?.cancel()
        restoring = nil
        if let tap {
            tap.setTargetGain(targetGain)
            return
        }
        let created = makeTap()
        tap = created
        let requested = targetGain
        starting = Task {
            do {
                try await created.begin(targetGain: requested)
                starting = nil
                if wanted {
                    created.setTargetGain(self.targetGain)
                } else {
                    release()
                }
            } catch {
                starting = nil
                release()
                if wanted { onFailure(error) }
            }
        }
    }

    /// Ramps other apps back to full volume and tears down the tap once the fade finishes, or immediately if still starting.
    public func unduck() {
        wanted = false
        guard let tap else { return }
        if starting != nil { return }
        tap.setTargetGain(1)
        restoring?.cancel()
        let delay = restoreDelay
        restoring = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, !wanted else { return }
            restoring = nil
            release()
        }
    }

    private func release() {
        restoring?.cancel()
        restoring = nil
        tap?.stop()
        tap = nil
    }
}
