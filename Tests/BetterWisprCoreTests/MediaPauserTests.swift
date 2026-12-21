import CoreAudio
import Foundation
import Testing
@testable import BetterWisprCore
@testable import BetterWispr

actor FakeMediaPlayers: MediaPlayers, OtherAppsAudio, OtherAppsDucking {
    private(set) var states: [MediaApp: PlayerState]
    private(set) var volumes: [MediaApp: Int]
    private(set) var log: [String] = []
    private let muteError: (any Error)?
    private let duckError: (any Error)?

    init(_ states: [MediaApp: PlayerState], volumes: [MediaApp: Int] = [:], muteError: (any Error)? = nil, duckError: (any Error)? = nil) {
        self.states = states
        self.volumes = volumes
        self.muteError = muteError
        self.duckError = duckError
    }

    func set(_ app: MediaApp, to state: PlayerState) {
        states[app] = state
    }

    func state(of app: MediaApp) -> PlayerState {
        states[app] ?? .unavailable
    }

    func volume(of app: MediaApp) -> Int? {
        volumes[app]
    }

    func setVolume(_ volume: Int, for app: MediaApp) {
        log.append("volume \(app) \(volume)")
        volumes[app] = volume
    }

    func pause(_ app: MediaApp) {
        log.append("pause \(app)")
        states[app] = .paused
    }

    func play(_ app: MediaApp) {
        log.append("play \(app)")
        states[app] = .playing
    }

    func mute(onFailure: @escaping @MainActor @Sendable (any Error) -> Void) async {
        if let muteError { return await onFailure(muteError) }
        log.append("mute")
    }

    func unmute() {
        log.append("unmute")
    }

    func duck(to gain: Float, onFailure: @escaping @MainActor @Sendable (any Error) -> Void) async {
        if let duckError { return await onFailure(duckError) }
        log.append("duck \(Int((gain * 100).rounded()))")
    }

    func unduck() {
        log.append("unduck")
    }
}

@Test @MainActor func resumePlaysOnlyTheAppsThePauseStopped() async {
    let players = FakeMediaPlayers([.music: .playing, .spotify: .paused])
    let pauser = MediaPauser(players: players, otherApps: nil)
    pauser.pause()
    await pauser.pending?.value
    #expect(await players.log == ["pause music"])
    pauser.resume()
    await pauser.pending?.value
    #expect(await players.log == ["pause music", "play music"])
    #expect(await players.states == [.music: .playing, .spotify: .paused])
}

@Test(arguments: [PlayerState.stopped, .playing])
@MainActor func resumeLeavesAnAppTheUserChangedDuringDictation(userState: PlayerState) async {
    let players = FakeMediaPlayers([.music: .playing])
    let pauser = MediaPauser(players: players, otherApps: nil)
    pauser.pause()
    await pauser.pending?.value
    await players.set(.music, to: userState)
    pauser.resume()
    await pauser.pending?.value
    #expect(await players.log == ["pause music"])
    #expect(await players.states[.music] == userState)
}

@Test @MainActor func quickRestartRunsPauseResumeAndPauseInOrder() async {
    let players = FakeMediaPlayers([.music: .playing])
    let pauser = MediaPauser(players: players, otherApps: nil)
    pauser.pause()
    pauser.resume()
    pauser.pause()
    await pauser.pending?.value
    #expect(await players.log == ["pause music", "play music", "pause music"])
    #expect(await players.states[.music] == .paused)
}

@Test @MainActor func unusedPauserStaysIdleAndUnreachableAppsAreNeverCommanded() async {
    let players = FakeMediaPlayers([.spotify: .playing])
    let pauser = MediaPauser(players: players, otherApps: nil)
    pauser.resume()
    #expect(pauser.pending == nil)
    #expect(await players.log.isEmpty)
    pauser.pause()
    pauser.resume()
    await pauser.pending?.value
    #expect(await players.log == ["pause spotify", "play spotify"])
}

@MainActor
private func dictationModel(_ players: FakeMediaPlayers, in folder: URL,
                            useSystemDuck: Bool = false,
                            callInProgress: @escaping @MainActor () -> Bool = { false }) -> AppModel {
    let model = AppModel(store: LocalStore(directory: folder), startsServices: false,
                         mediaPauser: MediaPauser(players: players, otherApps: players,
                                                  ducking: useSystemDuck ? players : nil,
                                                  callInProgress: callInProgress))
    model.settings.soundEffects = false
    model.settings.musicModeWhileDictating = false
    model.settings.pauseMediaWhileDictating = false
    model.settings.muteOtherAppsWhileDictating = false
    return model
}

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}

private struct MuteFailure: Error {}

@Test(arguments: [true, false])
@MainActor func thePauseSettingPausesMediaWhileTheMicrophoneIsHeldAndNeverMutes(enabled: Bool) async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing])
    let model = dictationModel(players, in: folder)
    model.settings.pauseMediaWhileDictating = enabled
    model.phase = .preparing
    model.phase = .recording
    await model.mediaPauser.pending?.value
    #expect(await players.log == (enabled ? ["pause music"] : []))
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == (enabled ? ["pause music", "play music"] : []))
    #expect((model.mediaPauser.pending == nil) == !enabled)
}

@Test @MainActor func failingCancellingAndDiscardingADictationEachResumePausedMedia() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing])
    let model = dictationModel(players, in: folder)
    model.settings.pauseMediaWhileDictating = true
    model.phase = .preparing
    model.phase = .failed(.noSpeech)
    model.phase = .preparing
    model.cancelRecording()
    model.phase = .recording
    model.cancelRecording()
    model.phase = .recording
    model.discardRecording()
    await model.mediaPauser.pending?.value
    #expect(model.phase == .idle)
    #expect(await players.log == Array(repeating: ["pause music", "play music"], count: 4).flatMap { $0 })
    #expect(await players.states[.music] == .playing)
}

@Test @MainActor func theMuteSettingWorksAloneAndLeavesPlayersPlaying() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing])
    let model = dictationModel(players, in: folder)
    model.settings.muteOtherAppsWhileDictating = true
    model.phase = .preparing
    model.phase = .recording
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["mute", "unmute"])
    #expect(await players.states[.music] == .playing)
}

@Test @MainActor func otherAppsStayAudibleUntilTheRecorderIsCapturingAndComeBackBeforeMusic() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing])
    let model = dictationModel(players, in: folder)
    model.settings.pauseMediaWhileDictating = true
    model.settings.muteOtherAppsWhileDictating = true
    model.phase = .preparing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music"])
    model.phase = .recording
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music", "mute"])
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music", "mute", "unmute", "play music"])
}

@Test @MainActor func aDictationThatEndsWhileStillPreparingNeverMutes() async {
    let exits: [@MainActor (AppModel) -> Void] = [
        { $0.phase = .failed(.noSpeech) },
        { $0.cancelRecording() },
        { $0.discardRecording() },
    ]
    for exit in exits {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let players = FakeMediaPlayers([:])
        let model = dictationModel(players, in: folder)
        model.settings.muteOtherAppsWhileDictating = true
        model.phase = .preparing
        exit(model)
        await model.mediaPauser.pending?.value
        #expect(await players.log.isEmpty)
    }
}

@Test @MainActor func everyWayOutOfARecordingUnmutesOtherApps() async {
    let exits: [@MainActor (AppModel) -> Void] = [
        { $0.phase = .transcribing },
        { $0.phase = .failed(.noSpeech) },
        { $0.cancelRecording() },
        { $0.discardRecording() },
        { $0.keepDictationForQuit(); $0.discardRecording() },
    ]
    for exit in exits {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let players = FakeMediaPlayers([:])
        let model = dictationModel(players, in: folder)
        model.settings.muteOtherAppsWhileDictating = true
        model.phase = .recording
        exit(model)
        await model.mediaPauser.pending?.value
        #expect(await players.log == ["mute", "unmute"])
    }
}

@Test(arguments: [MeetingPhase.starting, .recording])
@MainActor func dictatingDuringMeetingNotesPausesPlayersButLeavesOtherAppsAudible(meetingPhase: MeetingPhase) async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing])
    let model = dictationModel(players, in: folder)
    model.settings.pauseMediaWhileDictating = true
    model.settings.muteOtherAppsWhileDictating = true
    let meeting = UUID()
    model.meetings.runs[meeting] = MeetingRun(meetingID: meeting, phase: meetingPhase)
    model.phase = .preparing
    model.phase = .recording
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music"])
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music", "play music"])
}

@Test @MainActor func dictatingDuringACallLeavesOtherAppsAudibleAndNeverUnmutes() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing])
    let model = dictationModel(players, in: folder, callInProgress: { true })
    model.settings.pauseMediaWhileDictating = true
    model.settings.muteOtherAppsWhileDictating = true
    model.phase = .preparing
    model.phase = .recording
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music", "play music"])
}

@Test(arguments: [
    (["us.zoom.xos"], true),
    (["com.apple.avconferenced"], true),
    (["com.google.Chrome.helper"], true),
    (["com.apple.WebKit.GPU"], true),
    (["org.betterwispr.app", "com.tinyspeck.slackmacgap"], true),
    (["org.betterwispr.app", "com.apple.dt.Xcode"], false),
    ([], false),
])
func aCallIsAssumedWhenAKnownCallAppOrABrowserUsesTheMicrophone(recording: [String], expected: Bool) {
    #expect(MeetingPlatform.mayBeInCall(recording: recording) == expected)
}

@Test @MainActor func turningTheSettingOffMidDictationStillUnmutesOtherApps() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([:])
    let model = dictationModel(players, in: folder)
    model.settings.muteOtherAppsWhileDictating = true
    model.phase = .recording
    model.settings.muteOtherAppsWhileDictating = false
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["mute", "unmute"])
}

@Test @MainActor func aFailedMuteIsReportedKeepsTheDictationGoingAndNeverUnmutes() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing], muteError: MuteFailure())
    let model = dictationModel(players, in: folder)
    model.settings.pauseMediaWhileDictating = true
    model.settings.muteOtherAppsWhileDictating = true
    var failures: [any Error] = []
    model.mediaPauser.onMuteFailure = { failures.append($0) }
    model.phase = .preparing
    model.phase = .recording
    await model.mediaPauser.pending?.value
    #expect(failures.count == 1)
    #expect(failures.first is MuteFailure)
    #expect(model.phase == .recording)
    #expect(await players.log == ["pause music"])
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music", "play music"])
}

@Test @MainActor func unmutingTwiceOrWithoutAMuteDoesNothing() async {
    let players = FakeMediaPlayers([:])
    let pauser = MediaPauser(players: players, otherApps: players, callInProgress: { false })
    pauser.unmuteOtherApps()
    #expect(pauser.pending == nil)
    pauser.muteOtherApps()
    pauser.unmuteOtherApps()
    pauser.unmuteOtherApps()
    await pauser.pending?.value
    #expect(await players.log == ["mute", "unmute"])
}

@available(macOS 14.2, *)
@MainActor
private final class FakeTap: MutingTap {
    var failure: (any Error)?
    private(set) var events: [String] = []
    private let release: AsyncStream<Void>?
    private let releaseContinuation: AsyncStream<Void>.Continuation?

    init(holdsStart: Bool = false) {
        if holdsStart {
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            release = stream
            releaseContinuation = continuation
        } else {
            release = nil
            releaseContinuation = nil
        }
    }

    func begin() async throws {
        events.append("begin")
        if let release { for await _ in release {} }
        if let failure { throw failure }
    }

    func finishStart() {
        releaseContinuation?.finish()
    }

    func untilStarting() async {
        while events.isEmpty { await Task.yield() }
    }

    func stop() {
        events.append("stop")
    }
}

@available(macOS 14.2, *)
@Test @MainActor func aFailedTapIsStoppedReportedAndRetriedNextTime() async {
    let failing = FakeTap()
    failing.failure = MuteFailure()
    let working = FakeTap()
    var taps = [failing, working]
    let mute = SystemAudioMute(makeTap: { taps.removeFirst() })
    var failures: [any Error] = []
    mute.mute { failures.append($0) }
    await mute.starting?.value
    #expect(failures.first is MuteFailure)
    #expect(failing.events == ["begin", "stop"])
    mute.mute { failures.append($0) }
    await mute.starting?.value
    #expect(working.events == ["begin"])
    #expect(failures.count == 1)
    mute.unmute()
    #expect(working.events == ["begin", "stop"])
}

@available(macOS 14.2, *)
@Test @MainActor func mutingTwiceUsesOneTapAndUnmutingWithoutOneDoesNothing() async {
    let tap = FakeTap()
    var made = 0
    let mute = SystemAudioMute(makeTap: { made += 1; return tap })
    mute.unmute()
    #expect(made == 0)
    mute.mute { _ in }
    await mute.starting?.value
    mute.mute { _ in }
    #expect(made == 1)
    mute.unmute()
    mute.unmute()
    #expect(tap.events == ["begin", "stop"])
}

@available(macOS 14.2, *)
@Test @MainActor func aStopDuringTheStartIsHeldUntilItReturnsThenReleasesTheTap() async {
    let tap = FakeTap(holdsStart: true)
    let mute = SystemAudioMute(makeTap: { tap })
    mute.mute { _ in }
    await tap.untilStarting()
    mute.unmute()
    #expect(tap.events == ["begin"])
    tap.finishStart()
    await mute.starting?.value
    #expect(tap.events == ["begin", "stop"])
}

@available(macOS 14.2, *)
@Test @MainActor func aStartThatFailsAfterTheDictationEndedIsCleanedUpWithoutAMessage() async {
    let tap = FakeTap(holdsStart: true)
    tap.failure = MuteFailure()
    let mute = SystemAudioMute(makeTap: { tap })
    var failures: [any Error] = []
    mute.mute { failures.append($0) }
    await tap.untilStarting()
    mute.unmute()
    tap.finishStart()
    await mute.starting?.value
    #expect(tap.events == ["begin", "stop"])
    #expect(failures.isEmpty)
}

@available(macOS 14.2, *)
@Test @MainActor func aNewDictationReusesAStartStillWaitingAndKeepsTheMute() async {
    let tap = FakeTap(holdsStart: true)
    var made = 0
    let mute = SystemAudioMute(makeTap: { made += 1; return tap })
    mute.mute { _ in }
    await tap.untilStarting()
    mute.unmute()
    mute.mute { _ in }
    tap.finishStart()
    await mute.starting?.value
    #expect(made == 1)
    #expect(tap.events == ["begin"])
    mute.unmute()
    #expect(tap.events == ["begin", "stop"])
}

@available(macOS 14.2, *)
@Test @MainActor func aStartStillWaitingForAudioHoldsUpNeitherMusicNorQuit() async {
    let players = FakeMediaPlayers([.music: .playing])
    let tap = FakeTap(holdsStart: true)
    let mute = SystemAudioMute(makeTap: { tap })
    let pauser = MediaPauser(players: players, otherApps: mute, callInProgress: { false })
    pauser.pause()
    pauser.muteOtherApps()
    await pauser.pending?.value
    await tap.untilStarting()
    pauser.unmuteOtherApps()
    pauser.resume()
    await pauser.pending?.value
    #expect(await players.log == ["pause music", "play music"])
    #expect(tap.events == ["begin"])
    tap.finishStart()
    await mute.starting?.value
    #expect(tap.events == ["begin", "stop"])
}

@Test @MainActor func duckedVolumeScalesRelativeToCurrentAndNeverRaisesQuietAudio() {
    #expect(MediaPauser.duckedVolume(from: 100, factor: 0.25) == 25)
    #expect(MediaPauser.duckedVolume(from: 80, factor: 0.25) == 20)
    #expect(MediaPauser.duckedVolume(from: 50, factor: 0.25) == 13)
    #expect(MediaPauser.duckedVolume(from: 20, factor: 0.25) == 5)
    #expect(MediaPauser.duckedVolume(from: 5, factor: 0.25) == 1)
    #expect(MediaPauser.duckedVolume(from: 2, factor: 0.75) == 1)
    #expect(MediaPauser.duckedVolume(from: 1, factor: 0.25) == nil)
    #expect(MediaPauser.duckedVolume(from: 0, factor: 0.25) == nil)
    #expect(MediaPauser.duckedVolume(from: 100, factor: 0.0) == 5)
    #expect(MediaPauser.duckedVolume(from: 100, factor: 1.0) == 75)
}

@Test func eachPlayerReadsItsOwnVolumeProperty() {
    #expect(MediaApp.music.volumeProperty == "pVol")
    #expect(MediaApp.spotify.volumeProperty == "pSVo")
}

@Test @MainActor func musicModeNeverLowersAPlayerVolumeDuringACall() async {
    let players = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let pauser = MediaPauser(players: players, otherApps: nil, ducking: nil, callInProgress: { true })
    pauser.duck(to: 0.25)
    await pauser.pending?.value
    #expect(await players.log.isEmpty)
    #expect(await players.volumes[.music] == 80)
}

@Test @MainActor func musicModeNeverDucksOtherAppsDuringACall() async {
    let players = FakeMediaPlayers([:])
    let pauser = MediaPauser(players: players, otherApps: nil, ducking: players, callInProgress: { true })
    pauser.duck(to: 0.25)
    await pauser.pending?.value
    pauser.restoreVolume()
    await pauser.pending?.value
    #expect(await players.log.isEmpty)
}

@Test @MainActor func musicModeFallsBackToPausingDuringACall() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let model = dictationModel(players, in: folder, useSystemDuck: true, callInProgress: { true })
    model.settings.musicModeWhileDictating = true
    model.settings.pauseMediaWhileDictating = true
    model.settings.muteOtherAppsWhileDictating = true
    model.phase = .recording
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music"])
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["pause music", "play music"])
}

@Test @MainActor func musicModeLowersOnlyPlayingAppsAndRestoresTheirVolumes() async {
    let players = FakeMediaPlayers([.music: .playing, .spotify: .paused], volumes: [.music: 80, .spotify: 60])
    let pauser = MediaPauser(players: players, otherApps: nil, ducking: nil)
    pauser.duck(to: 0.25)
    await pauser.pending?.value
    #expect(await players.log == ["volume music 20"])
    #expect(await players.volumes == [.music: 20, .spotify: 60])
    pauser.restoreVolume()
    await pauser.pending?.value
    #expect(await players.log == ["volume music 20", "volume music 80"])
    #expect(await players.volumes == [.music: 80, .spotify: 60])
}

@Test @MainActor func musicModeRespectsManualVolumeChangeAndToleratesRoundingDrift() async {
    let changed = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let pauser1 = MediaPauser(players: changed, otherApps: nil, ducking: nil)
    pauser1.duck(to: 0.25)
    await pauser1.pending?.value
    await changed.setVolume(55, for: .music)
    pauser1.restoreVolume()
    await pauser1.pending?.value
    #expect(await changed.volumes[.music] == 55)

    let drifted = FakeMediaPlayers([.spotify: .playing], volumes: [.spotify: 80])
    let pauser2 = MediaPauser(players: drifted, otherApps: nil, ducking: nil)
    pauser2.duck(to: 0.25)
    await pauser2.pending?.value
    await drifted.setVolume(19, for: .spotify)
    pauser2.restoreVolume()
    await pauser2.pending?.value
    #expect(await drifted.volumes[.spotify] == 80)
}

@Test @MainActor func musicModeQuickRestartAndDoubleDuckPreserveOriginalVolume() async {
    let players = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let pauser = MediaPauser(players: players, otherApps: nil, ducking: nil)
    pauser.duck(to: 0.25)
    pauser.duck(to: 0.25)
    pauser.restoreVolume()
    pauser.duck(to: 0.25)
    pauser.restoreVolume()
    await pauser.pending?.value
    #expect(await players.log == ["volume music 20", "volume music 80", "volume music 20", "volume music 80"])
    #expect(await players.volumes[.music] == 80)
}

@Test @MainActor func musicModeIsOnByDefaultReplacesPauseAndMuteAndRestoresOnAllExits() async {
    let exits: [@MainActor (AppModel) -> Void] = [
        { $0.phase = .transcribing },
        { $0.phase = .failed(.noSpeech) },
        { $0.cancelRecording() },
        { $0.discardRecording() },
        { $0.keepDictationForQuit(); $0.discardRecording() },
    ]
    for exit in exits {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let players = FakeMediaPlayers([.music: .playing], volumes: [.music: 60])
        let model = AppModel(store: LocalStore(directory: folder), startsServices: false,
                             mediaPauser: MediaPauser(players: players, otherApps: players, ducking: nil, callInProgress: { false }))
        model.settings.soundEffects = false
        #expect(model.settings.musicModeWhileDictating)
        #expect(model.settings.musicModeVolumeLevel == 0.30)
        model.phase = .preparing
        model.phase = .recording
        await model.mediaPauser.pending?.value
        #expect(await players.log == ["volume music 18"])
        #expect(await players.states[.music] == .playing)
        exit(model)
        await model.mediaPauser.pending?.value
        #expect(await players.log == ["volume music 18", "volume music 60"])
    }
}

@Test @MainActor func systemMusicModeLowersAllOtherAppsAndRestoresOnAllExits() async {
    let exits: [@MainActor (AppModel) -> Void] = [
        { $0.phase = .transcribing },
        { $0.phase = .failed(.noSpeech) },
        { $0.cancelRecording() },
        { $0.discardRecording() },
        { $0.keepDictationForQuit(); $0.discardRecording() },
    ]
    for exit in exits {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let players = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
        let model = dictationModel(players, in: folder, useSystemDuck: true)
        model.settings.musicModeWhileDictating = true
        model.settings.pauseMediaWhileDictating = true
        model.settings.muteOtherAppsWhileDictating = true
        model.phase = .preparing
        await model.mediaPauser.pending?.value
        #expect(await players.log.isEmpty)
        model.phase = .recording
        await model.mediaPauser.pending?.value
        #expect(await players.log == ["duck 30"])
        exit(model)
        await model.mediaPauser.pending?.value
        #expect(await players.log == ["duck 30", "unduck"])
    }
}

@Test @MainActor func systemMusicModeSkipsDuringCallsAndMeetings() async {
    let callFolder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: callFolder) }
    let callPlayers = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let callModel = dictationModel(callPlayers, in: callFolder, useSystemDuck: true, callInProgress: { true })
    callModel.settings.musicModeWhileDictating = true
    callModel.phase = .recording
    callModel.phase = .transcribing
    await callModel.mediaPauser.pending?.value
    #expect(await callPlayers.log.isEmpty)

    let meetingFolder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: meetingFolder) }
    let meetingPlayers = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let meetingModel = dictationModel(meetingPlayers, in: meetingFolder, useSystemDuck: true)
    meetingModel.settings.musicModeWhileDictating = true
    let meeting = UUID()
    meetingModel.meetings.runs[meeting] = MeetingRun(meetingID: meeting, phase: .recording)
    meetingModel.phase = .recording
    meetingModel.phase = .transcribing
    await meetingModel.mediaPauser.pending?.value
    #expect(await meetingPlayers.log.isEmpty)
}

@Test @MainActor func failedSystemDuckReportsFailureAndKeepsDictationGoing() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([:], duckError: MuteFailure())
    let model = dictationModel(players, in: folder, useSystemDuck: true)
    model.settings.musicModeWhileDictating = true
    var failures: [any Error] = []
    model.mediaPauser.onDuckFailure = { failures.append($0) }
    model.phase = .recording
    await model.mediaPauser.pending?.value
    #expect(failures.count == 1)
    #expect(failures.first is MuteFailure)
    #expect(model.phase == .recording)
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log.isEmpty)
}

@Test @MainActor func turningMusicModeOffMidDictationStillRestoresVolume() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let model = dictationModel(players, in: folder)
    model.settings.musicModeWhileDictating = true
    model.phase = .preparing
    model.phase = .recording
    model.settings.musicModeWhileDictating = false
    model.phase = .transcribing
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["volume music 24", "volume music 80"])
}

@Test @MainActor func failingWithMusicModeRestoresVolume() async {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let players = FakeMediaPlayers([.music: .playing], volumes: [.music: 80])
    let model = dictationModel(players, in: folder)
    model.settings.musicModeWhileDictating = true
    model.phase = .preparing
    model.phase = .recording
    model.phase = .failed(.noSpeech)
    await model.mediaPauser.pending?.value
    #expect(await players.log == ["volume music 24", "volume music 80"])
}

@available(macOS 14.2, *)
@MainActor
private final class FakeDuckTap: DuckingTap {
    var failure: (any Error)?
    private(set) var events: [String] = []
    private(set) var gains: [Float] = []
    private let release: AsyncStream<Void>?
    private let releaseContinuation: AsyncStream<Void>.Continuation?

    init(holdsStart: Bool = false) {
        if holdsStart {
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            release = stream
            releaseContinuation = continuation
        } else {
            release = nil
            releaseContinuation = nil
        }
    }

    func begin(targetGain: Float) async throws {
        events.append("begin")
        gains.append(targetGain)
        if let release { for await _ in release {} }
        if let failure { throw failure }
    }

    func setTargetGain(_ gain: Float) {
        events.append("gain")
        gains.append(gain)
    }

    func finishStart() {
        releaseContinuation?.finish()
    }

    func untilStarting() async {
        while events.isEmpty { await Task.yield() }
    }

    func stop() {
        events.append("stop")
    }
}

@available(macOS 14.2, *)
@Test @MainActor func systemAudioDuckReusesActiveAndRestoringTapAndRampsBeforeStopping() async {
    let tap = FakeDuckTap()
    var made = 0
    let duck = SystemAudioDuck(restoreDelay: .milliseconds(25), makeTap: { made += 1; return tap })
    duck.duck(to: 0.3) { _ in }
    await duck.starting?.value
    #expect(made == 1)
    #expect(tap.events == ["begin", "gain"])
    #expect(tap.gains == [0.3, 0.3])
    duck.unduck()
    #expect(tap.events == ["begin", "gain", "gain"])
    #expect(tap.gains.last == 1)
    duck.duck(to: 0.35) { _ in }
    #expect(made == 1)
    #expect(tap.gains.last == 0.35)
    duck.unduck()
    await duck.restoring?.value
    #expect(tap.events.last == "stop")
}

@available(macOS 14.2, *)
@Test @MainActor func systemAudioDuckWaitsForStartBeforeStoppingAndSuppressesLateFailure() async {
    let tap = FakeDuckTap(holdsStart: true)
    tap.failure = MuteFailure()
    let duck = SystemAudioDuck(restoreDelay: .zero, makeTap: { tap })
    var failures: [any Error] = []
    duck.duck(to: 0.3) { failures.append($0) }
    await tap.untilStarting()
    duck.unduck()
    #expect(tap.events == ["begin"])
    tap.finishStart()
    await duck.starting?.value
    #expect(tap.events == ["begin", "stop"])
    #expect(failures.isEmpty)
}

@available(macOS 14.2, *)
@Test func scaleAudioHandlesNonInterleavedInterleavedMixedAndNilBuffers() {
    var leftIn: [Float] = [1, 1, 1, 1]
    var rightIn: [Float] = [0.5, -0.5, 1, -1]
    var leftOut: [Float] = [9, 9, 9, 9]
    var rightOut: [Float] = [9, 9, 9, 9]
    var ramp = SystemAudioDuckTap.GainRamp()
    let inList = AudioBufferList.allocate(maximumBuffers: 2)
    let outList = AudioBufferList.allocate(maximumBuffers: 2)
    defer { free(inList.unsafeMutablePointer); free(outList.unsafeMutablePointer) }
    leftIn.withUnsafeMutableBufferPointer { lIn in
        rightIn.withUnsafeMutableBufferPointer { rIn in
            leftOut.withUnsafeMutableBufferPointer { lOut in
                rightOut.withUnsafeMutableBufferPointer { rOut in
                    inList[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: lIn.baseAddress)
                    inList[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: rIn.baseAddress)
                    outList[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: lOut.baseAddress)
                    outList[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: rOut.baseAddress)
                    SystemAudioDuckTap.scaleAudio(from: inList.unsafePointer, to: outList.unsafeMutablePointer,
                                                  ramp: &ramp, targetGain: 0.3, downAlpha: 0, upAlpha: 0)
                }
            }
        }
    }
    #expect(leftOut == [0.3, 0.3, 0.3, 0.3])
    #expect(rightOut == [0.15, -0.15, 0.3, -0.3])
    #expect(ramp.gain == 0.3)

    var interleavedIn: [Float] = [1, 0.5, 1, -0.5]
    var interleavedOut: [Float] = [9, 9, 9, 9]
    let iInList = AudioBufferList.allocate(maximumBuffers: 1)
    let iOutList = AudioBufferList.allocate(maximumBuffers: 1)
    defer { free(iInList.unsafeMutablePointer); free(iOutList.unsafeMutablePointer) }
    var fixedRamp = SystemAudioDuckTap.GainRamp()
    interleavedIn.withUnsafeMutableBufferPointer { src in
        interleavedOut.withUnsafeMutableBufferPointer { dst in
            iInList[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 16, mData: src.baseAddress)
            iOutList[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 16, mData: dst.baseAddress)
            SystemAudioDuckTap.scaleAudio(from: iInList.unsafePointer, to: iOutList.unsafeMutablePointer,
                                          ramp: &fixedRamp, targetGain: 0.3, downAlpha: 0, upAlpha: 0)
        }
    }
    #expect(interleavedOut == [0.3, 0.15, 0.3, -0.15])

    var mixedOut: [Float] = [9, 9, 9, 9]
    let mOutList = AudioBufferList.allocate(maximumBuffers: 1)
    defer { free(mOutList.unsafeMutablePointer) }
    var lIn2: [Float] = [1, 1]
    var rIn2: [Float] = [-1, 0.5]
    var upRamp = SystemAudioDuckTap.GainRamp(gain: 0.3, intermediateLog: log(0.3), currentLog: log(0.3))
    lIn2.withUnsafeMutableBufferPointer { l in
        rIn2.withUnsafeMutableBufferPointer { r in
            mixedOut.withUnsafeMutableBufferPointer { dst in
                inList[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 8, mData: l.baseAddress)
                inList[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 8, mData: r.baseAddress)
                mOutList[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 16, mData: dst.baseAddress)
                SystemAudioDuckTap.scaleAudio(from: inList.unsafePointer, to: mOutList.unsafeMutablePointer,
                                              ramp: &upRamp, targetGain: 1.0, downAlpha: 0, upAlpha: 0)
            }
        }
    }
    #expect(mixedOut == [1.0, -1.0, 1.0, 0.5])

    var zeroOut: [Float] = [9, 9]
    zeroOut.withUnsafeMutableBufferPointer { dst in
        iOutList[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 8, mData: dst.baseAddress)
        SystemAudioDuckTap.scaleAudio(from: nil, to: iOutList.unsafeMutablePointer, ramp: &upRamp, targetGain: 0.3, downAlpha: 0, upAlpha: 0)
    }
    #expect(zeroOut == [0, 0])
}

@available(macOS 14.2, *)
@Test func gainRampFormsASmoothSCurveAndHandlesMidFadeReversal() {
    let sampleRate = 48_000.0
    let down = SystemAudioDuckTap.smoothingAlpha(sampleRate: sampleRate, tau: SystemAudioDuckTap.fadeDownTau)
    let up = SystemAudioDuckTap.smoothingAlpha(sampleRate: sampleRate, tau: SystemAudioDuckTap.fadeUpTau)
    var ramp = SystemAudioDuckTap.GainRamp()
    var previous = ramp.gain
    var maxStep: Float = 0
    var at50ms: Float = 1
    var at100ms: Float = 1
    for frame in 1...24_000 {
        let value = ramp.advance(toward: 0.3, downAlpha: down, upAlpha: up)
        #expect(value <= previous + 0.00001)
        maxStep = max(maxStep, previous - value)
        previous = value
        if frame == 2_400 { at50ms = value }
        if frame == 4_800 { at100ms = value }
    }
    #expect(maxStep < 0.0005)
    #expect(at50ms > 0.65 && at50ms < 0.90)
    #expect(at100ms > 0.40 && at100ms < 0.65)
    #expect(abs(ramp.gain - 0.3) < 0.001)
    for _ in 0..<12_000 { _ = ramp.advance(toward: 0.3, downAlpha: down, upAlpha: up) }
    #expect(ramp.gain == 0.3)

    var reverse = SystemAudioDuckTap.GainRamp()
    for _ in 0..<4_000 { _ = reverse.advance(toward: 0.3, downAlpha: down, upAlpha: up) }
    let beforeCancel = reverse.gain
    let firstAfterCancel = reverse.advance(toward: 1.0, downAlpha: down, upAlpha: up)
    #expect(abs(firstAfterCancel - beforeCancel) < 0.001)
    for _ in 0..<31_200 { _ = reverse.advance(toward: 1.0, downAlpha: down, upAlpha: up) }
    #expect(reverse.gain > 0.99)
    for _ in 0..<30_000 { _ = reverse.advance(toward: 1.0, downAlpha: down, upAlpha: up) }
    #expect(reverse.gain == 1.0)
}

@Test func mutingCodeCannotChangeAMuteTheUserSetOnTheOutputDevice() throws {
    let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
    let files = ["BetterWispr/App/MediaPauser.swift", "BetterWisprCore/Audio/SystemAudioMute.swift", "BetterWisprCore/Audio/SystemAudioTap.swift", "BetterWisprCore/Audio/SystemAudioDuck.swift"]
    let deviceControls = ["kAudioDevicePropertyMute", "kAudioDevicePropertyVolumeScalar", "VirtualMainVolume", "VirtualMasterVolume", "AudioObjectSetPropertyData", "set volume"]
    for file in files {
        let source = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
        for control in deviceControls { #expect(!source.contains(control), "\(file) uses \(control)") }
    }
}
