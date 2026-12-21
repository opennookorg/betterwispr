import AppKit
import BetterWisprCore
import OSLog

enum MediaApp: String, CaseIterable, Sendable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var suite: String {
        switch self {
        case .music: "hook"
        case .spotify: "spfy"
        }
    }

    /// Music exposes `player volume`; Spotify only exposes `sound volume`.
    var volumeProperty: String {
        switch self {
        case .music: "pVol"
        case .spotify: "pSVo"
        }
    }
}

enum PlayerState: Sendable {
    case playing, paused, stopped, unavailable
}

protocol MediaPlayers: Sendable {
    func state(of app: MediaApp) async -> PlayerState
    func pause(_ app: MediaApp) async
    func play(_ app: MediaApp) async
    func volume(of app: MediaApp) async -> Int?
    func setVolume(_ volume: Int, for app: MediaApp) async
}

/// Silences apps that can't be paused, such as browsers, without changing whether they play.
protocol OtherAppsAudio: Sendable {
    func mute(onFailure: @escaping @MainActor @Sendable (any Error) -> Void) async
    func unmute() async
}

/// Lowers other apps' audio, including browser players such as YouTube Music, without changing output volume or mute.
protocol OtherAppsDucking: Sendable {
    func duck(to gain: Float, onFailure: @escaping @MainActor @Sendable (any Error) -> Void) async
    func unduck() async
}

@available(macOS 14.2, *)
extension SystemAudioMute: OtherAppsAudio {}

@available(macOS 14.2, *)
extension SystemAudioDuck: OtherAppsDucking {}

@MainActor
final class MediaPauser {
    private let players: any MediaPlayers
    private let otherApps: (any OtherAppsAudio)?
    private let ducking: (any OtherAppsDucking)?
    private let callInProgress: @MainActor () -> Bool
    private var paused: [MediaApp] = []
    private var ducked: [MediaApp: (original: Int, lowered: Int)] = [:]
    private var duckedOtherApps = false
    private var muted = false
    private(set) var pending: Task<Void, Never>?
    var onMuteFailure: (@MainActor (any Error) -> Void)?
    var onDuckFailure: (@MainActor (any Error) -> Void)?

    init(players: any MediaPlayers = AppleEventMediaPlayers(),
         otherApps: (any OtherAppsAudio)? = MediaPauser.systemMute(),
         ducking: (any OtherAppsDucking)? = MediaPauser.systemDuck(),
         callInProgress: @escaping @MainActor () -> Bool = { MeetingPlatform.mayBeInCall(recording: MicrophoneActivity.recordingBundleIDs()) }) {
        self.players = players
        self.otherApps = otherApps
        self.ducking = ducking
        self.callInProgress = callInProgress
    }

    static func systemMute() -> (any OtherAppsAudio)? {
        guard #available(macOS 14.2, *) else { return nil }
        return SystemAudioMute()
    }

    static func systemDuck() -> (any OtherAppsDucking)? {
        guard #available(macOS 14.2, *) else { return nil }
        return SystemAudioDuck()
    }

    /// Whether lowering other apps' audio goes through the system audio tap rather than lowering players' volume.
    static var ducksSystemAudio: Bool {
        if #available(macOS 14.2, *) { true } else { false }
    }

    /// Whether a known call app or a browser is recording, so Music mode leaves the call alone.
    var isInCall: Bool { callInProgress() }

    /// Lowers other apps' audio unless a call may be running, so nothing changes volume mid-call.
    func duck(to factor: Float) {
        guard !callInProgress() else { return }
        if let ducking {
            let clamped = min(max(factor, AppSettings.musicModeVolumeRange.lowerBound), AppSettings.musicModeVolumeRange.upperBound)
            let previous = pending
            pending = Task {
                await previous?.value
                duckedOtherApps = true
                await ducking.duck(to: clamped) { error in
                    Logger(subsystem: "org.betterwispr.app", category: "MediaPauser").error("Couldn’t lower other apps: \(error.localizedDescription, privacy: .public)")
                    self.duckedOtherApps = false
                    self.onDuckFailure?(error)
                }
            }
            return
        }
        let previous = pending
        pending = Task {
            await previous?.value
            for app in MediaApp.allCases where ducked[app] == nil {
                guard await players.state(of: app) == .playing,
                      let original = await players.volume(of: app),
                      let lowered = Self.duckedVolume(from: original, factor: factor) else { continue }
                await players.setVolume(lowered, for: app)
                ducked[app] = (original: original, lowered: lowered)
            }
        }
    }

    func restoreVolume() {
        guard let previous = pending else { return }
        pending = Task {
            await previous.value
            if duckedOtherApps {
                duckedOtherApps = false
                await ducking?.unduck()
            }
            let saved = ducked
            ducked = [:]
            for app in MediaApp.allCases {
                guard let volumes = saved[app],
                      let current = await players.volume(of: app),
                      abs(current - volumes.lowered) <= 2 else { continue }
                await players.setVolume(volumes.original, for: app)
            }
        }
    }

    static func duckedVolume(from original: Int, factor: Float) -> Int? {
        guard original >= 2 else { return nil }
        let clamped = min(max(factor, AppSettings.musicModeVolumeRange.lowerBound), AppSettings.musicModeVolumeRange.upperBound)
        return max(1, min(original - 1, Int((Double(original) * Double(clamped)).rounded())))
    }

    func pause() {
        let previous = pending
        pending = Task {
            await previous?.value
            for app in MediaApp.allCases where await players.state(of: app) == .playing {
                await players.pause(app)
                paused.append(app)
            }
        }
    }

    func resume() {
        guard let previous = pending else { return }
        pending = Task {
            await previous.value
            let apps = paused
            paused = []
            for app in apps where await players.state(of: app) == .paused {
                await players.play(app)
            }
        }
    }

    /// Mutes other apps unless a call may be running; a failure is reported and leaves them audible.
    func muteOtherApps() {
        guard otherApps != nil, !callInProgress() else { return }
        let previous = pending
        pending = Task {
            await previous?.value
            muted = true
            await otherApps?.mute { error in
                Logger(subsystem: "org.betterwispr.app", category: "MediaPauser").error("Couldn’t mute other apps: \(error.localizedDescription, privacy: .public)")
                self.muted = false
                self.onMuteFailure?(error)
            }
        }
    }

    func unmuteOtherApps() {
        guard let previous = pending else { return }
        pending = Task {
            await previous.value
            guard muted else { return }
            muted = false
            await otherApps?.unmute()
        }
    }
}

/// Never reports or commands a player, for models that don't start services.
struct NoMediaPlayers: MediaPlayers {
    func state(of app: MediaApp) async -> PlayerState { .unavailable }
    func pause(_ app: MediaApp) async {}
    func play(_ app: MediaApp) async {}
    func volume(of app: MediaApp) async -> Int? { nil }
    func setVolume(_ volume: Int, for app: MediaApp) async {}
}

struct AppleEventMediaPlayers: MediaPlayers {
    @concurrent
    func state(of app: MediaApp) async -> PlayerState {
        guard let specifier = Self.propertySpecifier("pPlS") else { return .unavailable }
        let reply = Self.send("core", "getd", to: app, directObject: specifier)
        switch reply?.paramDescriptor(forKeyword: Self.code("----"))?.enumCodeValue {
        case Self.code("kPSP"): return .playing
        case Self.code("kPSp"): return .paused
        case Self.code("kPSS"): return .stopped
        default: return .unavailable
        }
    }

    @concurrent
    func volume(of app: MediaApp) async -> Int? {
        guard let specifier = Self.propertySpecifier(app.volumeProperty) else { return nil }
        let reply = Self.send("core", "getd", to: app, directObject: specifier)
        guard let descriptor = reply?.paramDescriptor(forKeyword: Self.code("----"))?.coerce(toDescriptorType: typeSInt32) else { return nil }
        let value = Int(descriptor.int32Value)
        return (0...100).contains(value) ? value : nil
    }

    @concurrent
    func setVolume(_ volume: Int, for app: MediaApp) async {
        guard let specifier = Self.propertySpecifier(app.volumeProperty) else { return }
        let bounded = Int32(min(max(volume, 0), 100))
        Self.send("core", "setd", to: app, directObject: specifier, data: NSAppleEventDescriptor(int32: bounded))
    }

    @concurrent
    func pause(_ app: MediaApp) async {
        Self.send(app.suite, "Paus", to: app)
    }

    @concurrent
    func play(_ app: MediaApp) async {
        Self.send(app.suite, "Play", to: app)
    }

    @concurrent
    static func requestPermission() async {
        for app in MediaApp.allCases {
            guard let target = AppleEventTarget.descriptor(for: app.rawValue) else { continue }
            AppleEventTarget.allowed(target, askingUser: true)
        }
    }

    private static func propertySpecifier(_ property: String) -> NSAppleEventDescriptor? {
        guard let specifier = NSAppleEventDescriptor.record().coerce(toDescriptorType: code("obj ")) else { return nil }
        specifier.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: code("want"))
        specifier.setDescriptor(.null(), forKeyword: code("from"))
        specifier.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: code("form"))
        specifier.setDescriptor(NSAppleEventDescriptor(typeCode: code(property)), forKeyword: code("seld"))
        return specifier
    }

    @discardableResult
    private static func send(_ eventClass: String, _ eventID: String, to app: MediaApp,
                             directObject: NSAppleEventDescriptor? = nil,
                             data: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor? {
        guard let target = AppleEventTarget.descriptor(for: app.rawValue), AppleEventTarget.allowed(target, askingUser: false) else { return nil }
        let event = NSAppleEventDescriptor(eventClass: code(eventClass), eventID: code(eventID), targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let directObject { event.setParam(directObject, forKeyword: code("----")) }
        if let data { event.setParam(data, forKeyword: code("data")) }
        return try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1)
    }

    private static func code(_ text: String) -> FourCharCode {
        text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
