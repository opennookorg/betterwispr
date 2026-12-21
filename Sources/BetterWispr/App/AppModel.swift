import AppKit
import AVFoundation
@preconcurrency import ApplicationServices
import BetterWisprCore
import Carbon.HIToolbox
import IOKit.hidsystem
import Observation
import OSLog
import ServiceManagement
import UniformTypeIdentifiers

enum RecordingPhase: Equatable {
    case idle, preparing, recording, transcribing
    case cancelled, completed(String)
    /// Pasted and about to press the send key; a new dictation in the meantime takes over the send.
    case sending
    case failed(DictationFailure)
    case unpasted(String)
    case translationFailed
    /// Waiting, with no timeout, for the user to approve what happens to a long dictation.
    case asking(DictationQuestion)

    var isBusy: Bool { self == .preparing || self == .recording || self == .transcribing }
    var isAsking: Bool { if case .asking = self { true } else { false } }
    /// Escape cancels a busy dictation, holds back a pending send, and answers no to a question.
    var armsCancelShortcut: Bool { isBusy || self == .sending || isAsking }
    var holdsMicrophone: Bool { self == .preparing || self == .recording }
}

enum DictationQuestion: Equatable {
    case send(duration: TimeInterval, model: SpeechModel)
    case paste(duration: TimeInterval, app: String?)
    case translate(destination: String)

    var title: String {
        switch self {
        case .send(let duration, let model): L10n.tr("Send %@ of audio to %@?", String(Self.length(duration)), String(model.audioDestination ?? model.localizedName))
        case .translate(let destination): L10n.tr("Send this transcript to %@ for translation?", destination)
        case .paste(let duration, let app): L10n.tr("Paste this %@ dictation into %@?", String(Self.length(duration)), String(app ?? L10n.tr("the focused app")))
        }
    }
    var message: String {
        switch self {
        case .send: L10n.tr("If you don’t send it, the recording stays on your Mac.")
        case .paste: L10n.tr("Copy instead leaves the text on your clipboard.")
        case .translate: L10n.tr("If you decline, the dictation is delivered without translation.")
        }
    }
    var approval: String {
        switch self {
        case .send(_, let model): model.recordingAction(onDevice: (title: L10n.tr("Send"), help: "")).title
        case .paste: L10n.tr("Paste")
        case .translate: L10n.tr("Translate")
        }
    }
    var refusal: String {
        switch self {
        case .send: L10n.tr("Don’t send")
        case .translate: L10n.tr("Don’t translate")
        case .paste: L10n.tr("Copy instead")
        }
    }

    private static func length(_ duration: TimeInterval) -> String {
        Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2).locale(L10n.locale))
    }
}

struct DictationFailure: Equatable {
    var title: String
    var message: String
    var needsAccessibility = false
    var symbol: String {
        if needsAccessibility { return "lock.shield" }
        if self == .noSpeech { return "waveform.slash" }
        return "exclamationmark.triangle"
    }

    static func releasedEarly(_ trigger: String) -> DictationFailure {
        DictationFailure(title: L10n.tr("Keep holding %@.", String(trigger)), message: L10n.tr("Wait for the bars to move, then speak and release."))
    }
    static let noSpeech = DictationFailure(title: L10n.tr("No speech heard."), message: L10n.tr("Move closer to your microphone and try again."))
    static let pasteBlocked = DictationFailure(title: L10n.tr("Copied, not pasted."), message: L10n.tr("Allow Accessibility so text lands at your cursor. Press ⌘V for now."), needsAccessibility: true)
}

/// Owns temporary audio through transcription and the short cancellation undo window.
@MainActor
final class DictationRecording {
    let audio: RecordedAudio
    /// The speech model to use; Try again after a failure switches it to the one selected now.
    var model: SpeechModel
    /// The copy kept in Failed Dictations after this recording failed to transcribe.
    var keptURL: URL?
    /// The user already agreed to send this recording off this Mac, so a long one isn't asked about again.
    var uploadApproved = false
    let settings: AppSettings
    let vocabulary: [VocabularyEntry]
    let target: NSRunningApplication?
    let targetElement: AXUIElement?
    let targetWindow: AXUIElement?
    let mode: WritingMode?
    /// Set for Dictate and format: the kind of app the text lands in and the user's examples there.
    let format: DictationFormat?
    let context: Task<DictationContext, Never>?
    /// Shift was held when the dictation started or finished, or no rule and no recognized prompt matched, so the send is skipped.
    let holdsBackReturn: Bool
    /// The app whose pending Return this dictation took over; its text follows the text pasted there just before.
    let continuesIn: pid_t?
    /// Pieces recognized, and edits started, while recording.
    var streamed: StreamedPieces?
    var translationLanguage: String?
    var suppressesVoiceTranslation = false
    /// When recording stopped, for timing logs.
    var stoppedAt = ContinuousClock.now

    init(audio: RecordedAudio, model: SpeechModel, settings: AppSettings, vocabulary: [VocabularyEntry],
         target: NSRunningApplication?, targetElement: AXUIElement? = nil, targetWindow: AXUIElement? = nil, mode: WritingMode? = nil, format: DictationFormat? = nil,
         context: Task<DictationContext, Never>? = nil, holdsBackReturn: Bool = false, continuesIn: pid_t? = nil) {
        self.audio = audio
        self.model = model
        self.settings = settings
        self.vocabulary = vocabulary
        self.target = target
        self.targetElement = targetElement
        self.targetWindow = targetWindow
        self.mode = mode
        self.format = format
        self.context = context
        self.holdsBackReturn = holdsBackReturn
        self.continuesIn = continuesIn
    }

    deinit {
        context?.cancel()
        try? FileManager.default.removeItem(at: audio.url)
    }
}

/// What a Parakeet dictation recognized and began editing while it was still recording.
struct StreamedPieces {
    let modelID: String
    let language: String
    let pieces: [String]
    let segmentedSamples: Int
    let receivedSamples: Int
    /// The live preview's first word after the pieces, which the recognized rest must start with.
    let wordAfterPieces: String?
    let vocabularyFixes: Int
    /// Edits of prepared pieces, keyed by the prepared text, started with `editSettings`.
    let edits: [String: Task<String?, Never>]
    let editSettings: AppSettings
}

@MainActor
protocol SegmentedSpeechProvider: SpeechProvider {
    func transcribe(samples: [Float], language: String?, vocabulary: [String], screenTerms: [String]) async throws -> (text: String, vocabularyFixes: Int)
}

extension ParakeetProvider: SegmentedSpeechProvider {}

struct ModelInstallation: Equatable {
    let id: String
    let token = UUID()
    var progress = 0.0
    var failure: String?

    var progressLabel: String {
        progress < 0.9 ? L10n.tr("Downloading… %@%%", String(Int(progress / 0.9 * 100))) : L10n.tr("Setting up on this Mac…")
    }
}

@MainActor @Observable
final class AppModel {
    static let onboardingVersion = 1
    static let phraseBoosterID = "phrase-booster"
    static let speakerDetectionID = "speaker-detection"
    static let builtInModelID = "built-in-model"
    static let unpastedCardSeconds = 5.0
    static let cancellationSeconds = 5.0

    var selectedPage: AppPage = .overview {
        // Opening the Notetaker, from the sidebar or a started meeting, shows its notes rather than the calendar.
        didSet { if selectedPage == .meetings { meetingsShowsCalendar = false } }
    }
    /// The Notetaker page shows the calendar instead of the notes list.
    var meetingsShowsCalendar = false
    /// The tab the Settings window shows.
    var settingsTab: SettingsTab = .general
    /// A Settings row to scroll to and briefly highlight, named by its `settingAnchor` id.
    var settingsFocus: String?
    var phase: RecordingPhase = .idle {
        didSet {
            cardDismissal?.cancel()
            cardDeadline = nil
            if phase != .recording { showsTranslationLanguages = false }
            if phase.isBusy != oldValue.isBusy {
                scheduleIdleUnload()
                if !phase.isBusy {
                    if microphoneKeyShortcutRetryPending, capturingRecorder == nil {
                        registerShortcut()
                    } else {
                        syncShiftShortcut()
                    }
                }
            }
            if phase.armsCancelShortcut != oldValue.armsCancelShortcut { onBusyChange?(phase.armsCancelShortcut) }
            switch (oldValue == .recording, phase == .recording) {
            case (false, true) where meetings.capturingID == nil:
                if settings.musicModeWhileDictating, !mediaPauser.isInCall {
                    mediaPauser.duck(to: settings.musicModeVolumeLevel)
                } else if settings.muteOtherAppsWhileDictating {
                    mediaPauser.muteOtherApps()
                }
            case (true, false):
                mediaPauser.unmuteOtherApps()
                mediaPauser.restoreVolume()
            default: break
            }
            switch (oldValue.holdsMicrophone, phase.holdsMicrophone) {
            case (false, true) where settings.pauseMediaWhileDictating && (!settings.musicModeWhileDictating || mediaPauser.isInCall): mediaPauser.pause()
            case (true, false): mediaPauser.resume()
            default: break
            }
            if !phase.holdsMicrophone, isExtendedRecording { isExtendedRecording = false }
            onPresentationChange?()
        }
    }
    private(set) var cardDeadline: Date?
    private(set) var cardDuration = 0.0
    private var cancelledRecording: DictationRecording?
    var canUndoCancellation: Bool { phase == .cancelled && cancelledRecording != nil }
    /// The dictation that just failed to transcribe; Try again transcribes it instead of recording a new one.
    private var failedRecording: DictationRecording?
    var canRetryFailure: Bool { failure != nil && failedRecording != nil }
    /// Recordings kept on disk after they failed to transcribe, newest first.
    private(set) var failedDictations: [FailedDictation] = []
    var statusMessage = ""
    var partialTranscript = ""
    var showsTranslationLanguages = false {
        didSet {
            if showsTranslationLanguages != oldValue { onPresentationChange?() }
        }
    }
    private(set) var nextTranslationLanguage: String?
    private(set) var recordingTranslationLanguage: String?
    private var suppressesVoiceTranslation = false
    var translationRecovery: (source: String, language: String, message: String)? {
        guard phase == .translationFailed, let failedTranslation else { return nil }
        return (failedTranslation.transcript.text, failedTranslation.language, failedTranslation.message)
    }
    @ObservationIgnored private var pendingTranslationSource: Transcript?
    private var failedTranslation: (transcript: Transcript, language: String, message: String)?
    /// Preview only; the pasted text always comes from the batch recognition.
    var liveTranscript = LiveTranscript()
    var voiceLevels = VoiceLevels()
    var isHeldSession = false
    /// The keystroke finishing the dictation now would post after pasting; nil leaves the text unsent.
    private(set) var sendKeystroke: SendKeystroke?
    var recordingDuration: TimeInterval = 0
    /// Flips once after `DictationLimits.extendedRecordingDuration` so waveform animations can throttle without observing `recordingDuration` every second.
    var isExtendedRecording = false
    var history: [Transcript] = []
    @ObservationIgnored private var unsavedDictationIDs: Set<UUID> = []
    var vocabulary: [VocabularyEntry] = []
    var settings = AppSettings()
    var notesCLICatalogs: [NotesCLI: NotesCLICatalog] = [:]
    var notesCatalogErrors: [NotesCLI: String] = [:]
    var loadingNotesCatalogs: Set<NotesCLI> = []
    var models: [SpeechModel] { SpeechModel.catalog + [.codex] + settings.speechConnections.map(\.speechModel) }
    @ObservationIgnored lazy var updater = AppUpdater()
    let meetings: MeetingModel
    let transcriptions: TranscriptionModel
    let meetingDetector: MeetingDetector
    var installation: ModelInstallation?
    var phraseBoosterInstalled = false
    var speakerDetectionInstalled = false
    var speakerDetectionQueued = false
    var microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    var accessibilityGranted = AXIsProcessTrusted()
    var calendarGranted = CalendarEvents.isAuthorized
    var calendarAccounts: [CalendarAccount] = []
    var shownCalendarEvents: [CalendarEvent] = []
    @ObservationIgnored let calendarEvents = CalendarEvents()
    var microphones: [AudioInputDevice] = []
    var automaticMicrophone: AudioInputDevice?
    var onPresentationChange: (() -> Void)?
    var onBusyChange: ((Bool) -> Void)?
    var onShowDashboard: (() -> Void)?
    var onShowNotetaker: ((UUID) -> Void)?

    @ObservationIgnored let mediaPauser: MediaPauser
    @ObservationIgnored let telemetry: TelemetryReporter
    /// Settings as last saved, so only keys the user changed are reported.
    @ObservationIgnored private var telemetryBaseline: AppSettings?
    @ObservationIgnored private let store: LocalStore
    @ObservationIgnored private let failedDictationStore: FailedDictationStore
    @ObservationIgnored private let recorder = AudioRecorder()
    @ObservationIgnored private let startsServices: Bool
    @ObservationIgnored private let translateDictation: (String, String, AppSettings) async throws -> String
    @ObservationIgnored private let correctionWatcher = CorrectionWatcher()
    /// One listener per configured keyboard trigger, so several dictation shortcuts can work at once.
    @ObservationIgnored var pushToTalkShortcuts: [(trigger: DictationTrigger, shortcut: any DictationHotKey)] = []
    @ObservationIgnored var handsFreeShortcuts: [(trigger: DictationTrigger, shortcut: any DictationHotKey)] = []
    /// The function key alone, which holds push to talk when configured and always feeds the double-tap trigger.
    @ObservationIgnored let functionTapShortcut: any DictationHotKey
    /// Makes each trigger's listener, so a test can hold the keyboard's hot keys without Carbon.
    @ObservationIgnored private let makeTriggerShortcut: (UInt32) -> any DictationHotKey
    @ObservationIgnored private let functionKeyTap = FunctionKeyTap()
    @ObservationIgnored private let mouseMonitor = MouseButtonMonitor()
    @ObservationIgnored private var doubleTap = DoubleTapTracker()
    /// The trigger whose press opened the held session, so another trigger's release can't finish it.
    @ObservationIgnored private var heldTrigger: DictationTrigger?
    /// Kept apart from `shortcutPressedAt` because another trigger may be holding a dictation while fn taps.
    @ObservationIgnored private var functionPressStarted: Date?
    /// Whether the held fn press became a chord, so its release ends the session instead of listening hands-free.
    @ObservationIgnored private var functionPressWasChord = false
    /// Monitors for a key pressed while the modifier-monitored function key is held, which that listener can't see.
    @ObservationIgnored private var functionKeyChordMonitors: [Any] = []
    @ObservationIgnored private var doubleTapRecordingWasActive = false
    private(set) var activeTrigger: DictationTrigger?
    private(set) var functionKeySystemAction = FunctionKeySystemAction.current()
    private(set) var inputMonitoringGranted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    @ObservationIgnored private let microphoneKeyRemap: MicrophoneKeyRemap
    private(set) var microphoneKeyRemapped = false
    var microphoneKeyOptionEnabled: Bool { microphoneKeyRemapped || settings.usesInternalMicrophoneKey }
    private(set) var microphoneKeyRecoveryNeeded = false
    private(set) var microphoneKeyError: String?
    @ObservationIgnored private var microphoneKeyWaitingForLock = false
    @ObservationIgnored private var microphoneKeyShortcutRetryPending = false
    @ObservationIgnored private let cancelShortcut = GlobalShortcut(id: 2)
    @ObservationIgnored private let customCancelShortcut = GlobalShortcut(id: 3)
    @ObservationIgnored private let selectedTextShortcut = GlobalShortcut(id: 4)
    @ObservationIgnored private let formatShortcut = GlobalShortcut(id: 5)
    @ObservationIgnored private var styleExampleStore: StyleExampleStore?
    /// The user's edits of formatted dictations; nil while the saved examples can't be read, so they are left untouched.
    private(set) var styleExamples: StyleExamples?
    @ObservationIgnored private var selectedTextCleanup: Task<Void, Never>?
    @ObservationIgnored private var microphoneObserver: AudioInputObserver?
    @ObservationIgnored private var shortcutWarning: String?
    @ObservationIgnored private var provider: (any SpeechProvider)?
    @ObservationIgnored private var preparedModelID: String?
    @ObservationIgnored private var loading: (id: String, task: Task<Void, any Error>)?
    @ObservationIgnored private var idleUnload: Task<Void, Never>?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var warmUp: Task<Void, Never>?
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var live: LiveTranscriber?
    @ObservationIgnored private var pieceEdits: (settings: AppSettings, tasks: [String: Task<String?, Never>])?
    @ObservationIgnored private var cardDismissal: Task<Void, Never>?
    @ObservationIgnored private var shortcutPressedAt: Date?
    /// Whether the shortcut that started this hold is the Dictate and format one, so the other listener's release can't finish it.
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var targetApplication: NSRunningApplication?
    @ObservationIgnored private var targetElement: AXUIElement?
    @ObservationIgnored private var targetWindow: AXUIElement?
    @ObservationIgnored private var writingMode: WritingMode?
    /// This dictation started from the Dictate and format shortcut.
    @ObservationIgnored private var formatsDictation = false
    @ObservationIgnored private var targetURL: String?
    @ObservationIgnored private var holdsBackReturn = false
    @ObservationIgnored private var pendingReturn: Task<Void, Never>?
    @ObservationIgnored private var pendingReturnApp: pid_t?
    /// The keystroke the target's focused field would get when last checked, and when that check started.
    @ObservationIgnored private var targetKeystroke: SendKeystroke?
    @ObservationIgnored private var acceptanceCheck: (started: ContinuousClock.Instant, task: Task<Void, Never>?)?
    @ObservationIgnored private var pendingNotSent: (() -> Void)?
    @ObservationIgnored private var continuesIn: pid_t?
    @ObservationIgnored private var earlierPasteEndsInSpace = false
    @ObservationIgnored private var dictationContext: Task<DictationContext, Never>?
    @ObservationIgnored private var activeRecording: DictationRecording?
    @ObservationIgnored private var feedbackSound: NSSound?
    @ObservationIgnored private var pendingAnswer: ((Bool) -> Void)?
    @ObservationIgnored private(set) var remindedHour = 0
    @ObservationIgnored private var storageIsReadable = true
    @ObservationIgnored private var installedModelIDs: Set<String> = []
    var modelRevision = 0

    var selectedModel: SpeechModel { models.first { $0.id == settings.selectedModelID } ?? models[0] }
    var isBusy: Bool { phase.isBusy }
    private(set) var capturingRecorder: UUID?
    var isInstalling: Bool { installation != nil && installation?.failure == nil }
    var needsOnboarding: Bool { storageIsReadable && settings.completedOnboardingVersion < Self.onboardingVersion }
    var failure: DictationFailure? { if case .failed(let failure) = phase { failure } else { nil } }
    var unpasted: String? { if case .unpasted(let text) = phase { text } else { nil } }
    var totalWords: Int { history.reduce(0) { $0 + $1.wordCount } }
    var totalDuration: TimeInterval { history.reduce(0) { $0 + $1.duration } }

    /// Connected microphones, plus the saved one while it is unplugged so pickers can still show it.
    var microphoneChoices: [AudioInputDevice] {
        guard let saved = settings.microphone, !microphones.contains(where: { $0.id == saved.id }) else { return microphones }
        return microphones + [saved]
    }

    init(store: LocalStore = LocalStore(), startsServices: Bool = true, mediaPauser: MediaPauser? = nil,
         microphoneKeyRemap: MicrophoneKeyRemap? = nil,
         makeTriggerShortcut: @escaping (UInt32) -> any DictationHotKey = { GlobalShortcut(id: $0) },
         translateDictation: @escaping (String, String, AppSettings) async throws -> String = DictationTranslator.translate) {
        self.store = store
        self.makeTriggerShortcut = makeTriggerShortcut
        functionTapShortcut = makeTriggerShortcut(20)
        self.microphoneKeyRemap = microphoneKeyRemap ?? MicrophoneKeyRemap(directory: store.directory)
        failedDictationStore = FailedDictationStore(directory: store.directory.appendingPathComponent("Failed Dictations", isDirectory: true))
        self.mediaPauser = mediaPauser ?? (startsServices ? MediaPauser() : MediaPauser(players: NoMediaPlayers(), otherApps: nil, ducking: nil))
        self.startsServices = startsServices
        self.translateDictation = translateDictation
        meetings = MeetingModel(store: startsServices ? nil : MeetingStore(directory: store.directory.appendingPathComponent("Meetings")))
        transcriptions = TranscriptionModel(store: startsServices ? nil : MeetingStore(directory: store.directory.appendingPathComponent("Transcriptions")))
        meetingDetector = MeetingDetector(meetings: meetings)
        // An unreadable workspace must never re-enable telemetry: a saved opt-out
        // lives in that file, so losing it counts as off, as it does for the MCP
        // server. Keep this guard on both the reporter and every later save.
        let loadedSettings: AppSettings
        let storageReadable: Bool
        do {
            let state = try store.load()
            settings = state.settings
            history = state.history
            vocabulary = state.vocabulary
            loadedSettings = state.settings
            storageReadable = true
        } catch {
            statusMessage = L10n.tr("Could not read your saved workspace. It has been left untouched: %@", String(error.localizedDescription))
            loadedSettings = AppSettings()
            storageReadable = false
        }
        // The workspace holds the person's choice, so an unreadable one keeps
        // the switch off rather than falling back to the default.
        var effectiveSettings = loadedSettings
        if !storageReadable { effectiveSettings.telemetryEnabled = false }
        let examplesStore = StyleExampleStore(url: store.directory.appendingPathComponent("style-examples.json"))
        if let examples = try? examplesStore.load() {
            styleExamples = examples
            styleExampleStore = examplesStore
        }
        let reporter = TelemetryReporter(store: store, enabled: storageReadable && effectiveSettings.telemetryEnabled)
        telemetry = reporter
        meetings.telemetry = reporter
        settings = effectiveSettings
        storageIsReadable = storageReadable
        meetingDetector.timeout = settings.meetingPromptTimeout.seconds
        if storageIsReadable, !settings.saveHistory { deleteKeptAudio() } else { pruneFailedDictations() }
        guard startsServices else {
            if storageReadable { telemetryBaseline = settings }
            return
        }
        self.mediaPauser.onMuteFailure = { ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t mute other apps"), $0)) }
        self.mediaPauser.onDuckFailure = { ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t lower other apps"), $0)) }
        let asksAppleEvents = settings.pauseMediaWhileDictating || (settings.musicModeWhileDictating && !MediaPauser.ducksSystemAudio)
        if asksAppleEvents { Task { await AppleEventMediaPlayers.requestPermission() } }
        AudioRecorder.removeLeftovers()
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                guard let self else { return }
                self.pruneFailedDictations()
            }
        }
        applyAppearance()
        migrateLegacyOnboarding()
        if !models.contains(where: { $0.id == settings.selectedModelID }) { settings.selectedModelID = "apple" }
        settings.launchAtLogin = SMAppService.mainApp.status == .enabled
        meetings.notesSettings = settings
        meetings.remembersVoices = settings.rememberVoices
        var configuredCLIs = Set([settings.notesCLI, settings.askSettings.notesCLI, settings.cleanupSettings.notesCLI].compactMap { $0 })
        if case .cli(let cli) = settings.translationSelection { configuredCLIs.insert(cli) }
        for cli in configuredCLIs { Task { await refreshNotesCLIModels(cli) } }
        refreshModels()
        refreshCalendars()
        recorder.onLevel = { [weak self] levels in self?.voiceLevels = levels }
        recorder.onError = { [weak self] error in
            guard let self else { return }
            guard self.phase == .recording else {
                (error as? RecordingInterruption)?.discardAudio()
                return
            }
            let language = self.recordingTranslationLanguage
            let suppressesVoiceTranslation = self.suppressesVoiceTranslation
            self.discardRecording()
            self.recordingInterrupted(by: error, title: L10n.tr("Couldn’t continue recording."),
                                      translationLanguage: language, suppressesVoiceTranslation: suppressesVoiceTranslation)
        }
        recorder.onFrameLimit = { [weak self] in self?.recordingReachedLimit() }
        refreshMicrophones()
        microphoneObserver = AudioInputObserver { [weak self] in self?.refreshMicrophones() }
        meetingDetector.isEnabled = settings.detectMeetings
        cancelShortcut.onPress = { [weak self] in self?.cancelOrHoldBack() }
        customCancelShortcut.onPress = { [weak self] in self?.cancelOrHoldBack() }
        selectedTextShortcut.onPress = { [weak self] in self?.cleanUpSelectedText() }
        formatShortcut.onPress = { [weak self] in self?.pushToTalkPressed(formatting: true, pressedAt: self?.formatShortcut.pressStartedAt) }
        formatShortcut.onRelease = { [weak self] in self?.pushToTalkReleased(nil) }
        onBusyChange = { [weak self] busy in self?.armCancelShortcut(busy) }
        warmUpSelectedModel()
        let warmUpAfterWake: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.warmUpSelectedModel(after: .seconds(3), reloading: self.settings.unloadModelWhenIdle == .never)
            }
        }
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: warmUpAfterWake)
        // A send counting down when the Mac sleeps must not land on wake, long after the user looked away.
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdBackReturn() }
        }
        _ = DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: warmUpAfterWake)
        if storageReadable { telemetryBaseline = settings }
    }

    /// A dictation trigger went down: hands-free triggers toggle, the function key feeds double-tap, the rest hold.
    func triggerPressed(_ trigger: DictationTrigger, formatting: Bool = false, pressedAt: Date? = nil) {
        if trigger.isFunctionTap { functionPressed() }
        else if settings.handsFreeTriggers.contains(trigger) {
            toggleRecording(formatting: formatting, trigger: formatting ? nil : trigger)
        }
        else if settings.tapsToHandsFree(trigger), isBusy, shortcutPressedAt == nil {
            // An upgraded Hold or tap trigger also finishes the hands-free session its own tap handed over to.
            toggleRecording(formatting: formatting)
        }
        else { pushToTalkPressed(formatting: formatting, trigger: trigger, pressedAt: pressedAt) }
    }

    func triggerReleased(_ trigger: DictationTrigger) {
        if trigger.isFunctionTap { functionReleased() }
        else { pushToTalkReleased(trigger) }
    }

    private func pushToTalkPressed(formatting: Bool, trigger: DictationTrigger? = nil, pressedAt: Date? = nil) {
        guard shortcutPressedAt == nil, !isBusy else { return }
        // A chord's press arrives after its keys went down, so the hold counts from the listener's own time.
        shortcutPressedAt = pressedAt ?? Date()
        heldTrigger = trigger
        startRecording(held: true, formatting: formatting, trigger: formatting ? nil : trigger)
    }

    /// The shortcut that started this dictation, for the hints that say how to finish it.
    private var activeShortcut: DictationShortcut { formatsDictation ? settings.formatShortcut : settings.primaryShortcut }

    var activeTriggerName: String {
        if formatsDictation { return settings.formatShortcut.displayName }
        // Once fn is no longer held, only the double-tap finishes the session it handed over.
        if activeTrigger?.isFunctionTap == true, functionPressStarted == nil { return L10n.tr("Double-tap fn") }
        return activeTrigger?.displayName ?? settings.primaryTriggerName
    }

    private func pushToTalkReleased(_ trigger: DictationTrigger?) {
        // Only the trigger that opened the session finishes it: another trigger pressed during the hold is ignored.
        guard let pressedAt = shortcutPressedAt, trigger == heldTrigger else { return }
        shortcutPressedAt = nil
        heldTrigger = nil
        guard phase == .preparing || phase == .recording else { return }
        // A workspace upgraded from Hold or tap keeps its quick tap: it keeps listening instead of finishing.
        let mode: DictationMode = trigger.map(settings.tapsToHandsFree) == true ? .hold : .holdOnly
        switch mode.release(afterHolding: Date().timeIntervalSince(pressedAt), recording: phase == .recording) {
        case .keepListening:
            isHeldSession = false
            if phase == .recording { statusMessage = listeningStatus }
        case .finish: finishRecording()
        case .abandon: abandon(.releasedEarly(activeTriggerName))
        }
    }

    /// The function key went down: it may hold push to talk, or begin the double-tap trigger.
    private func functionPressed() {
        doubleTapRecordingWasActive = isBusy
        doubleTap.press(Date())
        functionPressWasChord = false
        guard settings.pushToTalkTriggers.contains(where: \.isFunctionTap), !isBusy else { return }
        functionPressStarted = Date()
        startRecording(held: true, trigger: .keyboard(.functionTap))
    }

    /// The held function key became a chord such as fn ⌫, so its release ends the session instead of handing it to
    /// hands-free. Nothing is dropped here: whatever was said still finishes on the release.
    private func functionChorded() {
        guard functionPressStarted != nil else { return }
        functionPressWasChord = true
    }

    /// macOS disabled the tap, so the fn release never arrives: end the session the press started.
    private func functionAborted() {
        doubleTap.reset()
        guard functionPressStarted != nil else { return }
        functionPressStarted = nil
        guard phase == .preparing || phase == .recording else { return }
        if phase == .recording { finishRecording() } else { dropFunctionSession() }
    }

    /// When macOS doesn't claim the function key, a modifier listener hears it and no key chords at all, so watch for
    /// one here: the session then ends on the release the way it does with the event tap.
    private func startFunctionKeyChordMonitor() {
        stopFunctionKeyChordMonitor()
        let handler: (NSEvent) -> Void = { [weak self] event in
            // The Globe key pair macOS sends for fn is the key itself, not a chord.
            guard event.keyCode != 179 else { return }
            MainActor.assumeIsolated { self?.functionChorded() }
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            handler(event)
            return event
        }) {
            functionKeyChordMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler) {
            functionKeyChordMonitors.append(global)
        }
    }

    private func stopFunctionKeyChordMonitor() {
        functionKeyChordMonitors.forEach { NSEvent.removeMonitor($0) }
        functionKeyChordMonitors = []
    }

    /// Drops a function-key session with no card, because its press turned out not to be a dictation.
    private func dropFunctionSession() {
        guard phase == .preparing || phase == .recording else { return }
        discardRecording()
        statusMessage = ""
    }

    /// The function key came up: a tap keeps listening hands-free, a double-tap toggles it, a held press finishes.
    private func functionReleased() {
        // A chord ends the session it started instead of handing it to hands-free, and counts as no tap at all.
        if functionPressWasChord {
            functionPressStarted = nil
            doubleTap.reset()
            guard phase == .preparing || phase == .recording else { return }
            if phase == .recording { finishRecording() } else { dropFunctionSession() }
            return
        }
        switch doubleTap.release(Date()) {
        case .firstTap:
            guard functionPressStarted != nil else { return }
            functionPressStarted = nil
            guard phase == .preparing || phase == .recording else { return }
            isHeldSession = false
            if phase == .recording { statusMessage = listeningStatus }
        case .secondTap:
            functionPressStarted = nil
            if phase == .preparing || phase == .recording {
                // A second tap stops a session that was already under way, which may still be starting.
                guard doubleTapRecordingWasActive else { return }
                if phase == .recording { finishRecording() } else { cancelRecording() }
            } else {
                toggleRecording(formatting: false, trigger: .keyboard(.functionTap))
            }
        case .longPress:
            guard functionPressStarted != nil else { return }
            functionPressStarted = nil
            guard phase == .preparing || phase == .recording else { return }
            // Letting go before the microphone is running must end the session, as push to talk does.
            if phase == .recording { finishRecording() } else { abandon(.releasedEarly(activeTriggerName)) }
        }
    }

    func registerShortcut() {
        if let shortcut = settings.selectedTextShortcut { try? selectedTextShortcut.register(shortcut) }
        try? formatShortcut.register(settings.formatShortcut)
        registerDictationTriggers()
    }

    private func registerDictationTriggers() {
        let retriesMicrophoneKeyShortcut = microphoneKeyShortcutRetryPending
        microphoneKeyShortcutRetryPending = false
        (pushToTalkShortcuts + handsFreeShortcuts).forEach { $0.shortcut.unregister() }
        pushToTalkShortcuts = []
        handsFreeShortcuts = []
        mouseMonitor.stop()
        functionTapShortcut.unregister()
        // The function key is always wired, whether or not it is a listed trigger.
        functionTapShortcut.onPress = { [weak self] in self?.functionPressed() }
        functionTapShortcut.onRelease = { [weak self] in self?.functionReleased() }
        var id: UInt32 = 21  // 20 belongs to the fixed function-key listener
        var failed: [(shortcut: DictationShortcut, error: any Error)] = []
        func registerKeyboard(_ shortcut: DictationShortcut, handsFree: Bool) {
            let instance = makeTriggerShortcut(id)
            id += 1
            instance.onPress = { [weak self, weak instance] in self?.triggerPressed(.keyboard(shortcut), pressedAt: instance?.pressStartedAt) }
            instance.onRelease = { [weak self] in self?.triggerReleased(.keyboard(shortcut)) }
            // Shift is only useful for push-to-talk, the one mode that can send after pasting.
            do { try instance.register(shortcut, withShift: !handsFree && wantsShiftShortcut(for: shortcut)) } catch {
                failed.append((shortcut, error))
                return
            }
            if handsFree { handsFreeShortcuts.append((.keyboard(shortcut), instance)) } else { pushToTalkShortcuts.append((.keyboard(shortcut), instance)) }
        }
        for case .keyboard(let shortcut) in settings.pushToTalkTriggers where shortcut != .functionTap {
            registerKeyboard(shortcut, handsFree: false)
        }
        for case .keyboard(let shortcut) in settings.handsFreeTriggers where shortcut != .functionTap {
            registerKeyboard(shortcut, handsFree: true)
        }
        // While macOS claims fn, the event tap hears it; otherwise the modifier monitor does.
        let functionKeyWanted = settings.pushToTalkTriggers.contains(where: \.isFunctionTap)
        if AXIsProcessTrusted() {
            if FunctionKeySystemAction.current().interceptsTaps {
                functionKeyTap.onPress = { [weak self] in self?.functionPressed() }
                functionKeyTap.onRelease = { [weak self] in self?.functionReleased() }
                functionKeyTap.onChord = { [weak self] in self?.functionChorded() }
                functionKeyTap.onDisabled = { [weak self] in self?.functionAborted() }
                functionKeyTap.start()
            } else {
                functionKeyTap.stop()
            }
            if functionKeyTap.isRunning {
                functionTapShortcut.unregister()
            } else {
                do { try functionTapShortcut.register(.functionTap, withShift: false) } catch {
                    if functionKeyWanted { failed.append((.functionTap, error)) }
                }
            }
            // Only a fn that dictates can meet a chord, so the key monitors stay off for everyone else.
            if functionTapShortcut.isRegistered, functionKeyWanted {
                functionTapShortcut.onChordWhilePressed = { [weak self] in self?.functionChorded() }
                startFunctionKeyChordMonitor()
            } else {
                stopFunctionKeyChordMonitor()
            }
        } else {
            functionKeyTap.stop()
            stopFunctionKeyChordMonitor()
            if functionKeyWanted { failed.append((.functionTap, ShortcutError.accessibilityRequired)) }
        }
        // The microphone key only reaches a trigger that registered, so its option drops with the F5 trigger.
        if failed.contains(where: { $0.shortcut == .f5 }), microphoneKeyRemapped {
            restoreMicrophoneKey(disabling: true)
        }
        if let first = failed.first {
            if retriesMicrophoneKeyShortcut { microphoneKeyError = first.error.localizedDescription }
            statusMessage = L10n.tr("%@ Use the menu bar or Record button to dictate, or choose another shortcut in Settings.", String(first.error.localizedDescription))
            shortcutWarning = statusMessage
        } else if statusMessage == shortcutWarning {
            statusMessage = ""
        }
        if (settings.pushToTalkTriggers + settings.handsFreeTriggers).contains(where: {
            if case .mouse = $0 { return true }
            return false
        }) {
            mouseMonitor.onPress = { [weak self] button in self?.triggerPressed(.mouse(button: button)) }
            mouseMonitor.onRelease = { [weak self] button in self?.triggerReleased(.mouse(button: button)) }
            mouseMonitor.start()
        }
    }

    func suspendShortcut() {
        (pushToTalkShortcuts + handsFreeShortcuts).forEach { $0.shortcut.unregister() }
        functionTapShortcut.unregister()
        stopFunctionKeyChordMonitor()
        functionKeyTap.stop()
        mouseMonitor.stop()
        selectedTextShortcut.unregister()
        formatShortcut.unregister()
    }

    /// Makes one recorder the only one capturing; any other recorder stops when it sees this change.
    func beginKeyCapture(_ recorder: UUID) {
        capturingRecorder = recorder
        suspendShortcut()
    }

    /// Restores the shortcuts, unless another recorder has taken over and still needs them suspended.
    func endKeyCapture(_ recorder: UUID) {
        guard capturingRecorder == recorder else { return }
        capturingRecorder = nil
        if microphoneKeyShortcutRetryPending, isBusy { return }
        registerShortcut()
    }

    /// Remaps the firmware microphone key to the F5 rule while F5 is a dictation trigger, in either list.
    func setMicrophoneKeyRemapped(_ enabled: Bool) {
        guard !isBusy, capturingRecorder == nil else { return }
        guard enabled else {
            restoreMicrophoneKey(disabling: true)
            return
        }
        guard settings.hasMicrophoneKeyTrigger, !microphoneKeyRemapped, !microphoneKeyRecoveryNeeded else { return }
        guard ensureMicrophoneKeyShortcut() else { return }
        do {
            try microphoneKeyRemap.enable()
            microphoneKeyRemapped = true
            microphoneKeyRecoveryNeeded = false
            microphoneKeyError = nil
            do { try saveMicrophoneKeyPreference(true) }
            catch { microphoneKeyError = error.localizedDescription }
        } catch MicrophoneKeyRemap.RemapError.inUse {
            microphoneKeyError = MicrophoneKeyRemap.RemapError.inUse.localizedDescription
        } catch {
            microphoneKeyRecoveryNeeded = microphoneKeyRemap.needsRecovery
            microphoneKeyError = error.localizedDescription
        }
    }

    private func saveMicrophoneKeyPreference(_ enabled: Bool) throws {
        do {
            // Recovery can run in an instance that loaded its workspace before the remap.
            var current = try store.load()
            if current.settings.usesInternalMicrophoneKey != enabled {
                current.settings.usesInternalMicrophoneKey = enabled
                try store.save(current)
            }
            settings.usesInternalMicrophoneKey = enabled
            reportTelemetrySettings()
        } catch {
            throw MicrophoneKeyPreferenceSaveError(
                message: L10n.tr("Could not save settings: %@", String(error.localizedDescription))
            )
        }
    }

    /// The user declined sending a dictation to a remote translator.
    private struct TranslationDeclined: Error {}

    private struct MicrophoneKeyPreferenceSaveError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The F5 listener the keyboard rule needs is registered, in whichever list holds it.
    private var hasRegisteredMicrophoneKeyShortcut: Bool {
        (pushToTalkShortcuts + handsFreeShortcuts).contains { $0.trigger == .keyboard(.f5) && $0.shortcut.isRegistered }
    }

    @discardableResult
    func startDictationShortcut(retryDelay: Duration = .seconds(1)) -> Task<Void, Never>? {
        let restored = restoreMicrophoneKey(recovering: true)
        // A preference that lost its F5 trigger can't be honoured, so it is not left claiming to be on.
        if settings.usesInternalMicrophoneKey, !settings.hasMicrophoneKeyTrigger, !microphoneKeyRecoveryNeeded {
            try? saveMicrophoneKeyPreference(false)
        }
        registerShortcut()
        if restored, settings.usesInternalMicrophoneKey { setMicrophoneKeyRemapped(true) }
        guard !restored, microphoneKeyWaitingForLock else { return nil }
        return Task { [weak self] in
            for _ in 0..<3 {
                try? await Task.sleep(for: retryDelay)
                guard !Task.isCancelled, let self, self.microphoneKeyWaitingForLock else { return }
                if self.retryMicrophoneKeyRecovery() { return }
            }
        }
    }

    @discardableResult
    func retryMicrophoneKeyRecovery() -> Bool {
        guard restoreMicrophoneKey(recovering: true) else { return false }
        if settings.hasMicrophoneKeyTrigger, !hasRegisteredMicrophoneKeyShortcut {
            microphoneKeyShortcutRetryPending = true
            if !isBusy, capturingRecorder == nil { registerShortcut() }
        }
        return true
    }

    private func ensureMicrophoneKeyShortcut() -> Bool {
        if !hasRegisteredMicrophoneKeyShortcut { registerShortcut() }
        if hasRegisteredMicrophoneKeyShortcut { return true }
        microphoneKeyError = ShortcutError.unavailable(.f5).localizedDescription
        return false
    }

    @discardableResult
    func restoreMicrophoneKey(quitting: Bool = false, recovering: Bool = false, disabling: Bool = false) -> Bool {
        let abandonsPreference = recovering || disabling || (quitting && microphoneKeyRecoveryNeeded)
        do {
            let clearedJournal = try microphoneKeyRemap.restore {
                microphoneKeyRemapped = false
                if abandonsPreference { try saveMicrophoneKeyPreference(false) }
            }
            microphoneKeyRemapped = false
            // A manual deactivation also clears a saved preference if there was no journal.
            if disabling, !clearedJournal { try saveMicrophoneKeyPreference(false) }
            microphoneKeyRecoveryNeeded = false
            microphoneKeyWaitingForLock = false
            microphoneKeyError = nil
            if quitting { microphoneKeyShortcutRetryPending = false }
            return true
        } catch MicrophoneKeyRemap.RemapError.inUse {
            // An orphaned writer can hold the lock briefly at launch. A live
            // owner can keep it longer. Neither should be interrupted.
            microphoneKeyWaitingForLock = true
            microphoneKeyRecoveryNeeded = true
            microphoneKeyError = MicrophoneKeyRemap.RemapError.inUse.localizedDescription
            return quitting && !microphoneKeyRemapped
        } catch {
            microphoneKeyWaitingForLock = false
            microphoneKeyRecoveryNeeded = microphoneKeyRemap.needsRecovery
            microphoneKeyError = error.localizedDescription
            return false
        }
    }

    private func armCancelShortcut(_ busy: Bool) {
        if busy {
            var escapeModifiers = activeShortcut.cancelModifiers
            if let custom = settings.cancelShortcut {
                do {
                    try customCancelShortcut.register(custom)
                    if custom.keyCode == UInt32(kVK_Escape) {
                        escapeModifiers.removeAll { $0 == custom.modifiers }
                    }
                } catch {
                    // Keep the default Escape behavior if the custom binding is unavailable.
                }
            }
            cancelShortcut.register(keyCode: UInt32(kVK_Escape), modifiers: escapeModifiers)
        } else {
            cancelShortcut.unregister()
            customCancelShortcut.unregister()
        }
    }

    /// Applies new push-to-talk and hands-free triggers, rejecting duplicates and shortcuts other features already use.
    /// Triggers another app owns warn through the usual status message while the rest still work.
    func applyDictationTriggers(pushToTalk: [DictationTrigger], handsFree: [DictationTrigger]) {
        guard !isBusy else { return }
        let previous = (settings.pushToTalkTriggers, settings.handsFreeTriggers, settings.tapToHandsFreeShortcut)
        settings.pushToTalkTriggers = pushToTalk
        settings.handsFreeTriggers = handsFree
        // Removing or changing that trigger also gives up its tap, so the row never keeps a surprise.
        if let legacy = settings.tapToHandsFreeShortcut, !pushToTalk.contains(where: { trigger in
            guard case .keyboard(let shortcut) = trigger else { return false }
            return shortcut.overlaps(legacy)
        }) {
            settings.tapToHandsFreeShortcut = nil
        }
        settings.syncLegacyShortcut()
        // Clear an earlier warning first: registering below sets a fresh one when another app owns a trigger.
        if statusMessage == shortcutWarning { statusMessage = "" }
        do {
            try validateDictationTriggers()
        } catch {
            (settings.pushToTalkTriggers, settings.handsFreeTriggers, settings.tapToHandsFreeShortcut) = previous
            settings.syncLegacyShortcut()
            registerDictationTriggers()
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t use the shortcut"), error))
            return
        }
        // The microphone key stands in for the F5 rule, whichever list holds it. Losing that rule gives the key back
        // before anything else touches the keyboard, and the change is refused if it can't be given back, so a
        // rejected or dangerous change never reaches the disk.
        if !pushToTalk.contains(.keyboard(.f5)), !handsFree.contains(.keyboard(.f5)) {
            if (microphoneKeyRemapped || microphoneKeyRecoveryNeeded), !restoreMicrophoneKey(disabling: true) {
                (settings.pushToTalkTriggers, settings.handsFreeTriggers, settings.tapToHandsFreeShortcut) = previous
                settings.syncLegacyShortcut()
                ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t restore the microphone key"),
                                              MicrophoneKeyPreferenceSaveError(message: microphoneKeyError ?? "")))
                return
            }
            settings.usesInternalMicrophoneKey = false
        }
        registerDictationTriggers()
        saveSettings()
    }

    /// Puts the dictation triggers back the way a fresh install has them: Option Space for push to talk and no
    /// hands-free triggers beyond the fixed double-tap of the function key.
    func resetDictationTriggers() {
        applyDictationTriggers(pushToTalk: [.keyboard(.optionSpace)], handsFree: [])
    }

    private func validateDictationTriggers() throws {
        // The fixed double-tap already owns fn in hands-free mode, so a second listener would count one press twice.
        guard !settings.handsFreeTriggers.contains(where: \.isFunctionTap) else {
            throw ShortcutError.alreadyAssignedTrigger(.keyboard(.functionTap))
        }
        let all = settings.pushToTalkTriggers + settings.handsFreeTriggers
        let reserved = [settings.cancelShortcut, settings.selectedTextShortcut, settings.formatShortcut]
        for (index, trigger) in all.enumerated() {
            if case .keyboard(let shortcut) = trigger {
                guard !reserved.contains(where: { $0?.overlaps(shortcut) == true }) else { throw ShortcutError.alreadyAssigned(shortcut) }
            }
            // A chord's key is whichever member key was released last, so the same chord can be listed two ways.
            let repeats = all[(index + 1)...].contains { other in
                guard case .keyboard(let otherShortcut) = other, case .keyboard(let shortcut) = trigger else { return other == trigger }
                return otherShortcut.overlaps(shortcut)
            }
            guard !repeats else { throw ShortcutError.alreadyAssignedTrigger(trigger) }
        }
    }

    func changeCancelShortcut(_ shortcut: DictationShortcut?) {
        guard !isBusy else { return }
        if let shortcut {
            do {
                if shortcut.isModifierOnly { throw ShortcutError.needsKey }
                if settings.dictationKeyboardShortcuts.contains(where: { $0.overlaps(shortcut) }) || shortcut.overlaps(settings.selectedTextShortcut) || shortcut.overlaps(settings.formatShortcut) { throw ShortcutError.alreadyAssigned(shortcut) }
                try customCancelShortcut.register(shortcut)
                customCancelShortcut.unregister()
            } catch {
                ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t use %@", String(shortcut.displayName)), error))
                return
            }
        }
        settings.cancelShortcut = shortcut
        saveSettings()
    }

    /// Rechecks in the background which keystroke the target's focused field would take, at most once per `minimumInterval` and one
    /// check at a time, since Terminal and iTerm2 are asked through Apple Events.
    private func refreshTargetAcceptance(minimumInterval: Duration) {
        guard settings.sendsAfterPaste, let app = targetApplication else { return }
        if let check = acceptanceCheck, check.task != nil || check.started.duration(to: .now) < minimumInterval { return }
        let token = generation
        let settings = settings
        acceptanceCheck = (.now, Task { [weak self] in
            let keystroke = await SendAfterPaste.keystroke(for: app, settings: settings)
            guard let self, self.generation == token else { return }
            self.acceptanceCheck?.task = nil
            self.targetKeystroke = keystroke
            self.updateSendKeystroke()
        })
    }

    private var listeningStatus: String {
        let shortcut = activeTriggerName
        let finish = sendKeystroke != nil ? L10n.tr("send") : L10n.tr("finish")
        return isHeldSession ? L10n.tr("Listening. Release %@ to %@.", String(shortcut), String(finish)) : L10n.tr("Listening. Press %@ or click ✓ to %@.", String(shortcut), String(finish))
    }

    private func escapePressed() {
        if showsTranslationLanguages { showsTranslationLanguages = false; return }
        cancelOrHoldBack()
    }

    private func cancelOrHoldBack() {
        if phase.isAsking { answerQuestion(false) } else if phase == .sending { holdBackReturn() } else { cancelRecording() }
    }

    /// Shift held while starting or finishing a dictation pastes it without sending.
    private var shiftHeld: Bool { !activeShortcut.usesShift && NSEvent.modifierFlags.contains(.shift) }

    /// Waits for the paste and any takeover by a new dictation, then posts the key the target still asks for, if any.
    func pressSendKey(in app: NSRunningApplication, after delay: Duration, using paste: FocusedAppIntegration,
                      otherwise notSent: @escaping () -> Void,
                      resolving resolve: @escaping @MainActor (NSRunningApplication, AppSettings) async -> SendKeystroke? = SendAfterPaste.keystroke) {
        pendingReturnApp = app.processIdentifier
        pendingNotSent = notSent
        phase = .sending
        cardDuration = delay / .seconds(1)
        cardDeadline = Date().addingTimeInterval(cardDuration)
        pendingReturn = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            let settings = self.settings
            let keystroke = settings.sendsAfterPaste ? await resolve(app, settings) : nil
            guard !Task.isCancelled else { return }
            self.pendingReturn = nil
            self.pendingNotSent = nil
            let isCurrent = self.settings.sendToClaude == settings.sendToClaude && self.settings.sendRules == settings.sendRules
            let viaRule = SendAfterPaste.rule(for: app.bundleIdentifier, settings: settings) != nil
            let sent = isCurrent && keystroke.map { paste.press($0, in: app, requiringRecordedFocus: !viaRule) } ?? false
            if self.phase == .sending { self.phase = .idle }
            // A sent prompt leaves the field, so there is no correction to learn.
            guard !sent else { return }
            if !self.isBusy { self.present(.completed(L10n.tr("Pasted, not sent")), for: 1.6) }
            self.playFeedback(.attention)
            notSent()
        }
    }

    /// Leaves the pasted text in place without posting the send keystroke.
    func holdBackReturn() {
        pendingReturn?.cancel()
        pendingReturn = nil
        if phase == .sending { phase = .idle }
        pendingNotSent?()
        pendingNotSent = nil
    }

    /// Follows Shift while recording, so the capsule shows whether finishing now would send, and with which key.
    private func updateSendKeystroke(holdingBack: Bool? = nil) {
        let sends = settings.sendsAfterPaste && recordingTranslationLanguage == nil
            && !(holdingBack ?? (holdsBackReturn || shiftHeld)) ? targetKeystroke : nil
        guard sendKeystroke != sends else { return }
        sendKeystroke = sends
        if phase == .recording, statusMessage.hasPrefix(L10n.tr("Listening.")) { statusMessage = listeningStatus }
    }

    func changeSelectedTextShortcut(_ shortcut: DictationShortcut?) {
        guard !isBusy else { return }
        if let shortcut {
            do {
                if shortcut.isModifierOnly { throw ShortcutError.needsKey }
                if shortcut.keyCode == UInt32(kVK_Escape) { throw ShortcutError.cancelsDictation }
                if settings.dictationKeyboardShortcuts.contains(where: { $0.overlaps(shortcut) }) || shortcut.overlaps(settings.cancelShortcut) || shortcut.overlaps(settings.formatShortcut) { throw ShortcutError.alreadyAssigned(shortcut) }
                try selectedTextShortcut.register(shortcut)
            } catch {
                registerShortcut()
                ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t use %@", String(shortcut.displayName)), error))
                return
            }
        } else {
            selectedTextShortcut.unregister()
        }
        settings.selectedTextShortcut = shortcut
        saveSettings()
    }

    func changeFormatShortcut(_ shortcut: DictationShortcut) {
        guard !isBusy else { return }
        do {
            if shortcut.isModifierOnly, shortcut.modifiers.isEmpty { throw ShortcutError.needsKey }
            if shortcut.keyCode == UInt32(kVK_Escape) { throw ShortcutError.cancelsDictation }
            if settings.dictationKeyboardShortcuts.contains(where: { $0.overlaps(shortcut) }) || shortcut.overlaps(settings.cancelShortcut) || shortcut.overlaps(settings.selectedTextShortcut) { throw ShortcutError.alreadyAssigned(shortcut) }
            try formatShortcut.register(shortcut)
        } catch {
            registerShortcut()
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t use %@", String(shortcut.displayName)), error))
            return
        }
        settings.formatShortcut = shortcut
        saveSettings()
    }

    /// Keeps the user's edit of a formatted dictation as a style example, only while dictation history is saved.
    private func rememberStyle(_ edited: String, replacing original: String, for category: AppCategory) {
        guard settings.saveHistory, let store = styleExampleStore, var examples = styleExamples else { return }
        examples.record(edited, for: category, replacing: original)
        guard (try? store.save(examples)) != nil else { return }
        styleExamples = examples
    }

    func forgetStyleExamples() {
        guard let store = styleExampleStore else { return }
        do {
            try store.save(StyleExamples())
            styleExamples = StyleExamples()
        } catch {
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t forget your writing examples"), error))
        }
    }

    func cleanUpSelectedText() {
        holdBackReturn()
        guard selectedTextCleanup == nil else { showSelectedTextProgress(); return }
        selectedTextCleanup = Task { [weak self] in
            guard let self, let outcome = await self.selectedTextOutcome(), !Task.isCancelled else { return }
            self.selectedTextCleanup = nil
            ToastWindow.shared.show(outcome.toast(allowingAccessibility: self.requestAccessibility))
        }
    }

    private func selectedTextOutcome() async -> SelectedTextCleanupOutcome? {
        guard !isBusy else { return .busy }
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return .noOtherApp }
        guard !IsSecureEventInputEnabled() else { return .secureInput }
        let selection = await DictationContext.selection(in: app)
        let selected = selection?.text ?? ""
        guard !Task.isCancelled else { return nil }
        let settings = settings.cleanupSettings
        if let refusal = SelectedTextCleanupOutcome.refusal(of: selected, settings: settings) { return refusal }
        showSelectedTextProgress()
        let edited = await TranscriptPolisher.polish(selected.trimmingCharacters(in: .whitespacesAndNewlines), settings: settings,
                                                     vocabulary: VocabularyProcessor.hints(vocabulary), context: nil, formsLists: false)
        guard !Task.isCancelled else { return nil }
        guard let edited else { return .leftAsIs(model: settings.localizedNotesModelName) }
        guard let replacement = SelectedTextCleanupOutcome.replacement(keepingWhitespaceOf: selected, ifChangedTo: edited) else { return .alreadyClean }
        let currentSelection = await DictationContext.selection(in: app)
        let stillSelected = selection?.matches(currentSelection) == true
        guard !Task.isCancelled else { return nil }
        do {
            guard stillSelected else {
                _ = try await ClipboardIntegration().deliver(replacement, to: nil)
                return .copied
            }
            switch try await FocusedAppIntegration(keepsCopy: false, expectedFocus: selection?.element).deliver(replacement, to: app) {
            case .pasted(let name): return .replaced(in: name)
            case .copied, .copiedForManualPaste: return .copied
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func showSelectedTextProgress() {
        ToastWindow.shared.show(Toast(title: L10n.tr("Cleaning up…"), message: L10n.tr("With %@. Keep the text selected.", String(settings.cleanupSettings.localizedNotesModelName)),
                                      systemImage: "wand.and.stars", action: Toast.Action(title: L10n.tr("Cancel")) { [weak self] in
            self?.selectedTextCleanup?.cancel()
            self?.selectedTextCleanup = nil
        }))
    }

    func setNextTranslationLanguage(_ language: String?) {
        nextTranslationLanguage = language
        if let language { rememberTranslationLanguage(language) }
    }

    func toggleRecordingTranslation() {
        guard phase == .recording else { return }
        suppressesVoiceTranslation = recordingTranslationLanguage != nil
        recordingTranslationLanguage = suppressesVoiceTranslation ? nil : settings.preferredTranslationLanguage
        updateSendKeystroke()
    }

    func chooseRecordingTranslationLanguage(_ language: String) {
        guard phase == .recording else { return }
        if recordingTranslationLanguage != nil { recordingTranslationLanguage = language }
        rememberTranslationLanguage(language)
    }

    private func rememberTranslationLanguage(_ language: String) {
        guard language != settings.preferredTranslationLanguage else { return }
        settings.preferredTranslationLanguage = language
        // Saving a language must not reconfigure shortcuts while the key is held.
        do {
            try persist()
            reportTelemetrySettings()
        } catch {
            statusMessage = L10n.tr("Could not save settings: %@", String(error.localizedDescription))
        }
    }

    func setVoiceTranslationCommands(_ enabled: Bool) {
        settings.voiceTranslationCommands = enabled
        saveSettings()
    }

    func toggleRecording() {
        toggleRecording(formatting: false)
    }

    private func toggleRecording(formatting: Bool, trigger: DictationTrigger? = nil) {
        if phase == .recording { finishRecording(); return }
        // A second press before the microphone is running ends the session, as the double-tap does.
        if phase == .preparing { cancelRecording(); return }
        startRecording(held: false, formatting: formatting, trigger: trigger)
    }

    private func startRecording(held: Bool, formatting: Bool = false, trigger: DictationTrigger? = nil) {
        guard !isBusy else { return }
        // A trigger press must not answer the translation question on the user's behalf.
        if case .asking(.translate) = phase { return }
        activeTrigger = trigger
        answerQuestion(false)
        cancelledRecording = nil
        failedRecording = nil
        failedTranslation = nil
        feedbackSound?.stop()
        correctionWatcher.stop()
        guard isModelInstalled(selectedModel) else {
            selectedPage = .models
            fail(DictationFailure(title: L10n.tr("Download a model first."), message: L10n.tr("Download %@ in Models before recording.", String(selectedModel.localizedName))))
            return
        }
        guard !formatting || settings.cleanupSettings.notesSelection.formats else {
            selectedPage = .style
            fail(Self.formatProviderMissing)
            return
        }
        if let cleanup = selectedTextCleanup {
            cleanup.cancel()
            selectedTextCleanup = nil
            ToastWindow.shared.show(SelectedTextCleanupOutcome.busy.toast(allowingAccessibility: requestAccessibility))
        }
        targetApplication = NSWorkspace.shared.frontmostApplication
        if let app = targetApplication { SendAfterPaste.prepare(app, settings: settings) }
        targetElement = FocusedAppIntegration.focusedElement(in: targetApplication)
        targetWindow = FocusedAppIntegration.targetWindow(for: targetApplication, focusedElement: targetElement)
        let modes = settings.modes
        formatsDictation = formatting
        targetURL = nil
        let website = modes.needsWebsite || formatting ? targetApplication.flatMap(WebsiteReader.read) : nil
        writingMode = modes.match(app: targetApplication?.bundleIdentifier)?.mode
        holdsBackReturn = shiftHeld
        sendKeystroke = nil
        targetKeystroke = nil
        acceptanceCheck?.task?.cancel()
        acceptanceCheck = nil
        // "Oh wait, there's more": a new dictation during the wait takes over the send from the one before.
        continuesIn = pendingReturn == nil ? nil : pendingReturnApp
        pendingReturn?.cancel()
        pendingReturn = nil
        pendingNotSent = nil
        dictationContext?.cancel()
        dictationContext = website == nil ? captureContext(for: settings.applying(writingMode)) : nil
        isHeldSession = held
        let token = UUID()
        generation = token
        phase = .preparing
        statusMessage = L10n.tr("Starting microphone…")
        partialTranscript = ""
        liveTranscript = LiveTranscript()
        recordingDuration = 0
        isExtendedRecording = false
        remindedHour = 0
        let model = selectedModel
        let live = model.engine == .parakeet ? LiveTranscriber() : nil
        if settings.showLiveText && !settings.hideCapsuleWhileDictating {
            let language = settings.language == "auto" ? nil : settings.language
            let digits = settings.writesNumbersAsDigits
            live?.onUpdate = { [weak self] transcript in
                guard let self, self.generation == token else { return }
                self.liveTranscript = digits ? transcript.writingNumbersAsDigits(language: language) : transcript
            }
        }
        live?.onSampleLimit = { [weak self] in
            guard let self, self.generation == token else { return }
            self.recorder.stopLiveTap()
        }
        pieceEdits?.tasks.values.forEach { $0.cancel() }
        pieceEdits = nil
        live?.beginBuffering()
        self.live = live
        var onSamples: (@Sendable ([Float]) -> Void)?
        if let live { onSamples = { samples in Task { @MainActor in live.append(samples) } } }
        let maxDuration = settings.maximumRecordingDuration.duration
        // API dictation uploads finished pieces while the user speaks; the buffer keeps capture order without hopping threads.
        let liveAudio = model.connection?.api == .openAICompatible ? LiveAudioBuffer() : nil
        if let liveAudio {
            let preview = onSamples
            onSamples = { samples in
                liveAudio.append(samples)
                preview?(samples)
            }
        }
        operation = Task { [weak self, onSamples] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                try model.connection?.validateLanguage(self.settings.language)
                if model.engine == .apple {
                    try AppleSpeechProvider.checkAvailability(language: self.settings.language == "auto" ? nil : self.settings.language)
                }
                if model.requiresPreparationBeforeRecording { try await self.prepare(model) }
                try Task.checkCancellation()
                guard self.generation == token else { return }
                self.recorder.silenceThreshold = self.settings.silenceThreshold
                self.recorder.microphone = self.settings.microphone
                self.statusMessage = L10n.tr("Starting microphone…")
                if let liveAudio, let api = self.provider as? APISpeechProvider, self.preparedModelID == model.id {
                    api.beginLiveUpload(liveAudio, language: self.settings.language == "auto" ? nil : self.settings.language)
                }
                try await self.recorder.start(maximumDuration: maxDuration, onSamples: onSamples)
                let url = await website?.value
                try Task.checkCancellation()
                guard self.generation == token else { return }
                self.targetURL = url
                if let url, let app = self.targetApplication {
                    self.writingMode = modes.match(url: url, app: app.bundleIdentifier)?.mode
                    self.dictationContext = self.captureContext(for: self.settings.applying(self.writingMode))
                }
                self.microphoneGranted = true
                self.recordingTranslationLanguage = self.nextTranslationLanguage.take()
                self.suppressesVoiceTranslation = false
                self.phase = .recording
                self.playFeedback(.started)
                self.updateSendKeystroke()
                self.statusMessage = self.listeningStatus
                self.warmUpSelectedModel()
                self.warmUpNotesModel(token: token)
                self.startLivePreview(live, model: model, token: token)
                let started = Date()
                var lastRecordedSecond = -1
                self.ticker = Task { [weak self] in
                    while !Task.isCancelled {
                        let elapsed = Date().timeIntervalSince(started)
                        let extended = elapsed >= DictationLimits.extendedRecordingDuration
                        try? await Task.sleep(for: extended ? .seconds(1 - elapsed.truncatingRemainder(dividingBy: 1)) : .milliseconds(100))
                        guard !Task.isCancelled, let self, self.generation == token else { return }
                        let currentElapsed = Date().timeIntervalSince(started)
                        let wholeSecond = Int(currentElapsed)
                        if wholeSecond != lastRecordedSecond {
                            lastRecordedSecond = wholeSecond
                            self.advanceRecording(to: currentElapsed)
                        }
                        self.refreshTargetAcceptance(minimumInterval: extended ? .seconds(10) : .seconds(1))
                        self.updateSendKeystroke()
                    }
                }
            } catch {
                guard self.generation == token else { return }
                self.recorder.cancel()
                self.endLivePreview()
                (self.provider as? APISpeechProvider)?.discardLiveUpload()
                self.dictationContext.take()?.cancel()
                self.fail(DictationFailure(title: L10n.tr("Couldn’t start dictation."), message: error.localizedDescription))
            }
        }
    }

    func advanceRecording(to duration: TimeInterval) {
        recordingDuration = duration
        let extended = duration >= DictationLimits.extendedRecordingDuration
        if isExtendedRecording != extended { isExtendedRecording = extended }
        let hour = DictationLimits.reminderHour(after: duration)
        guard hour > remindedHour else { return }
        remindedHour = hour
        guard startsServices, let limit = recorder.maximumDuration else { return }
        let finish = isHeldSession
            ? L10n.tr("Release %@ to finish.", activeTriggerName)
            : L10n.tr("Press %@ to finish.", activeTriggerName)
        let limitLabel = Self.formattedLimit(limit)
        ToastWindow.shared.show(Toast(title: L10n.tr("Still recording"), message: hour == 1 ? L10n.tr("1h so far. %@ It stops by itself at about %@.", finish, limitLabel) : L10n.tr("%@h so far. %@ It stops by itself at about %@.", String(hour), finish, limitLabel), systemImage: "waveform"))
    }

    /// Finishes a recording whose file can't safely grow any longer; what was captured transcribes as usual.
    func recordingReachedLimit() {
        guard phase == .recording else { return }
        let limit = recorder.maximumDuration
        finishRecording()
        guard startsServices, let limit else { return }
        ToastWindow.shared.show(Toast(title: L10n.tr("Recording stopped"), message: L10n.tr("It reached the limit of %@. Transcribing what was captured.", Self.formattedLimit(limit)), systemImage: "stop.circle"))
    }

    private static func formattedLimit(_ duration: TimeInterval) -> String {
        Duration.seconds(duration.rounded()).formatted(.units(allowed: [.hours, .minutes], width: .wide, maximumUnitCount: 2).locale(L10n.locale))
    }

    /// Runs preview passes once the warm-up load has finished; it never starts a load itself.
    private func startLivePreview(_ live: LiveTranscriber?, model: SpeechModel, token: UUID) {
        guard let live else { return }
        let language = settings.language == "auto" ? nil : settings.language
        Task { @MainActor [weak self] in
            if let loading = self?.loading, loading.id == model.id { _ = try? await loading.task.value }
            guard let self, self.generation == token, self.preparedModelID == model.id,
                  let parakeet = self.provider as? ParakeetProvider else { return }
            let hints = VocabularyProcessor.hints(self.vocabulary)
            let spellsScreenNames = self.spellsScreenNames(with: model, settings: self.settings)
            parakeet.usesPhraseBooster = self.settings.usePhraseBooster
            parakeet.detectionLanguages = self.settings.dictationLanguages
            live.onSegment = { [weak self] in self?.editAhead($0, token: token) }
            live.start(pass: { try await parakeet.liveTranscribe($0, language: language) }, segment: { [weak self] samples in
                let context = self?.dictationContext
                let screenTerms = spellsScreenNames ? await context?.value(within: .milliseconds(300), cancellingOnTimeout: false)?.spellingTerms() ?? [] : []
                return try await parakeet.transcribe(samples: samples, language: language, vocabulary: hints, screenTerms: screenTerms)
            })
        }
    }

    /// The text the editor receives for recognized speech when cleanup is on and no mode was triggered by voice; matches `transcribe`.
    private static func prepared(_ raw: String, settings: AppSettings, entries: [VocabularyEntry], language: String?) -> String {
        let recognized = settings.chineseScript?.convert(raw, language: language) ?? raw
        let heard = VocabularyProcessor.correctedCommands(entries, in: TranscriptCleaner.clean(recognized, language: language))
        let digits = settings.writesNumbersAsDigits
        let spoken = language == nil || language?.hasPrefix("en") == true ? VoiceCommands.apply(heard.text, digits: digits) : heard.text
        return digits ? LocalizedSpokenNumbers.apply(spoken, language: language) : spoken
    }

    /// Starts Medium cleanup of a piece recognized while recording, so stopping only waits for the edit of the last piece.
    private func editAhead(_ recognized: String, token: UUID) {
        guard generation == token, phase == .recording, !formatsDictation else { return }
        let language = settings.language == "auto" ? nil : settings.language
        let editSettings = settings.applying(writingMode).cleanupSettings
        guard editSettings.cleanup == .medium, MeetingNotesGenerator.availability(settings: editSettings) == .available else { return }
        let spoken = Self.prepared(recognized, settings: settings, entries: settings.replacements(vocabulary), language: language)
        guard TranscriptCleaner.isEnglish(spoken, language: language), pieceEdits?.tasks[spoken] == nil else { return }
        let hints = VocabularyProcessor.hints(vocabulary)
        let context = settings.sharesContext(startedIn: writingMode, trigger: nil) ? dictationContext : nil
        let instructions = writingMode?.instructions ?? ""
        var edits = pieceEdits ?? (editSettings, [:])
        edits.tasks[spoken] = Task {
            await TranscriptPolisher.polish(spoken, settings: editSettings, vocabulary: hints,
                                            context: await context?.value(within: .seconds(1), cancellingOnTimeout: false), instructions: instructions, laysOutLists: false)
        }
        pieceEdits = edits
    }

    private func endLivePreview() {
        recorder.stopLiveTap()
        live?.cancel()
        live = nil
        liveTranscript = LiveTranscript()
    }

    private func finishRecording() {
        guard phase == .recording else { return }
        ticker?.cancel()
        ticker = nil
        voiceLevels = VoiceLevels()
        let token = generation
        let model = selectedModel
        let settings = settings
        let entries = vocabulary
        let target = targetApplication
        let targetElement = targetElement
        let targetWindow = targetWindow
        let mode = writingMode
        let format = dictationFormat
        let translationLanguage = recordingTranslationLanguage.take()
        let suppressesVoiceTranslation = suppressesVoiceTranslation
        let shiftHoldsBack = holdsBackReturn || shiftHeld || translationLanguage != nil
        let continuesIn = continuesIn
        updateSendKeystroke(holdingBack: shiftHoldsBack)
        let context = dictationContext.take()
        let live = live
        let stoppedAt = ContinuousClock.now
        phase = .transcribing
        statusMessage = L10n.tr("Finishing recording…")
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let audio = try await self.recorder.finish()
                let finishedAt = ContinuousClock.now
                await live?.stop()
                if self.live === live { self.live = nil }
                Logger(subsystem: "org.betterwispr.app", category: "DictationTiming").notice("Recording stopped: finish=\(String(describing: stoppedAt.duration(to: finishedAt)), privacy: .public) liveStop=\(String(describing: finishedAt.duration(to: .now)), privacy: .public) pieces=\(live?.segments.count ?? 0) duration=\(audio.duration)")
                let edits = self.pieceEdits
                self.pieceEdits = nil
                let streamed = live.flatMap { live in
                    live.hasPieces ? StreamedPieces(
                        modelID: model.id, language: settings.language, pieces: live.segments, segmentedSamples: live.segmentedSamples,
                        receivedSamples: live.receivedSamples, wordAfterPieces: live.wordAfterPieces, vocabularyFixes: live.vocabularyFixes,
                        edits: edits?.tasks ?? [:], editSettings: edits?.settings ?? settings) : nil
                }
                if streamed == nil { edits?.tasks.values.forEach { $0.cancel() } }
                guard self.generation == token, !Task.isCancelled else {
                    streamed?.edits.values.forEach { $0.cancel() }
                    try? FileManager.default.removeItem(at: audio.url)
                    (self.provider as? APISpeechProvider)?.discardLiveUpload()
                    return
                }
                self.recordingDuration = audio.duration
                guard audio.hasSpeech else {
                    streamed?.edits.values.forEach { $0.cancel() }
                    try? FileManager.default.removeItem(at: audio.url)
                    (self.provider as? APISpeechProvider)?.discardLiveUpload()
                    self.noSpeechHeard()
                    return
                }
                self.playFeedback(.finished)
                var holdsBackReturn = shiftHoldsBack
                if settings.sendsAfterPaste, !holdsBackReturn {
                    // Checked afresh as the dictation ends, since the field may have changed since the last check.
                    holdsBackReturn = if let target { await SendAfterPaste.keystroke(for: target, settings: settings) == nil } else { true }
                    guard self.generation == token else { return }
                    self.updateSendKeystroke(holdingBack: holdsBackReturn)
                }
                let recording = DictationRecording(audio: audio, model: model, settings: settings,
                                                   vocabulary: entries, target: target, targetElement: targetElement, targetWindow: targetWindow, mode: mode, format: format, context: context,
                                                   holdsBackReturn: holdsBackReturn, continuesIn: continuesIn)
                recording.streamed = streamed
                recording.translationLanguage = translationLanguage
                recording.suppressesVoiceTranslation = suppressesVoiceTranslation
                recording.stoppedAt = stoppedAt
                self.transcribe(recording)
            } catch {
                guard self.generation == token else {
                    (error as? RecordingInterruption)?.discardAudio()
                    return
                }
                self.recorder.cancel()
                self.endLivePreview()
                (self.provider as? APISpeechProvider)?.discardLiveUpload()
                self.recordingInterrupted(by: error, title: L10n.tr("Couldn’t finish recording."),
                                          translationLanguage: translationLanguage, suppressesVoiceTranslation: suppressesVoiceTranslation)
            }
        }
    }

    func transcribe(_ recording: DictationRecording) {
        if !recording.uploadApproved, DictationLimits.asksBeforeSending(duration: recording.audio.duration, isOnDevice: recording.model.processingLocation.isOnDevice) {
            ask(.send(duration: recording.audio.duration, model: recording.model)) { [weak self] approved in
                guard let self else { return }
                if approved {
                    recording.uploadApproved = true
                    self.transcribe(recording)
                } else {
                    let api = self.provider as? APISpeechProvider
                    // Only an OpenAI-compatible connection uploads while recording.
                    let sentWhileRecording = recording.model.connection?.api == .openAICompatible && api?.sentLiveAudio == true
                    api?.discardLiveUpload()
                    self.keepFailedDictation(recording)
                    let destination = String(recording.model.audioDestination ?? recording.model.localizedName)
                    let message = switch (sentWhileRecording, self.settings.saveHistory) {
                    case (true, true): L10n.tr("The first ten minutes went to %@ while you were recording and can’t be recalled. The rest stayed on your Mac and is kept in History.", destination)
                    case (true, false): L10n.tr("The first ten minutes went to %@ while you were recording and can’t be recalled. The rest stayed on your Mac, and you can try it again now.", destination)
                    case (false, true): L10n.tr("The recording stayed on your Mac and is kept in History.")
                    case (false, false): L10n.tr("The recording stayed on your Mac. You can try it again now.")
                    }
                    self.fail(DictationFailure(title: L10n.tr("Not sent."), message: message))
                }
            }
            return
        }
        let token = generation
        activeRecording = recording
        let streamed = recording.streamed
        recording.streamed = nil
        let audio = recording.audio
        let model = recording.model
        let language = recording.settings.language == "auto" ? nil : recording.settings.language
        let hints = VocabularyProcessor.hints(recording.vocabulary)
        let entries = recording.settings.replacements(recording.vocabulary)
        let context = recording.context
        let spellsScreenNames = self.spellsScreenNames(with: model, settings: recording.settings)
        let appBundleID = recording.target?.bundleIdentifier
        phase = .transcribing
        statusMessage = !model.processingLocation.isOnDevice ? L10n.tr("Transcribing with %@…", String(model.localizedName)) : L10n.tr("Transcribing on your Mac…")
        operation = Task { [weak self] in
            defer {
                streamed?.edits.values.forEach { $0.cancel() }
                if self?.generation == token { self?.activeRecording = nil }
            }
            guard let self else { return }
            var transcribed = false
            do {
                try Task.checkCancellation()
                let screenTerms = spellsScreenNames ? await context?.value(within: .milliseconds(300), cancellingOnTimeout: false)?.spellingTerms() ?? [] : []
                try await self.prepare(model, language: recording.settings.language)
                try Task.checkCancellation()
                guard self.generation == token, let provider = self.provider else { return }
                (provider as? WhisperKitProvider)?.detectionLanguages = recording.settings.dictationLanguages
                (provider as? ParakeetProvider)?.usesPhraseBooster = recording.settings.usePhraseBooster
                (provider as? ParakeetProvider)?.detectionLanguages = recording.settings.dictationLanguages
                let recognitionStarted = ContinuousClock.now
                var pieces: [String] = []
                var recognitionFixes = 0
                if let streamed, streamed.modelID == model.id, streamed.language == recording.settings.language,
                   let segmentProvider = provider as? any SegmentedSpeechProvider,
                   let rest = StreamedDictation.remainder(of: try await Task.detached { try ParakeetProvider.samples(of: audio.url) }.value,
                                                          segmentedSamples: streamed.segmentedSamples, receivedSamples: streamed.receivedSamples) {
                    let last = try await segmentProvider.transcribe(samples: rest, language: language, vocabulary: hints, screenTerms: screenTerms)
                    if StreamedDictation.joins(last.text, startingWith: streamed.wordAfterPieces) {
                        pieces = (streamed.pieces + [last.text]).filter { !$0.isEmpty }
                        recognitionFixes = streamed.vocabularyFixes + last.vocabularyFixes
                    }
                }
                let raw: String
                if pieces.isEmpty {
                    raw = try await provider.transcribe(audioURL: audio.url, language: language, vocabulary: hints, screenTerms: screenTerms)
                    recognitionFixes = provider.vocabularyFixes
                } else {
                    raw = pieces.joined(separator: " ")
                }
                Logger(subsystem: "org.betterwispr.app", category: "DictationTiming").notice("Recognition completed: elapsed=\(String(describing: recognitionStarted.duration(to: .now)), privacy: .public) pieces=\(pieces.count) empty=\(raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)")
                try Task.checkCancellation()
                guard self.generation == token else { return }
                let command = recording.settings.voiceTranslationCommands && !recording.suppressesVoiceTranslation
                    ? DictationTranslator.voiceCommand(in: raw) : nil
                // A spoken command names its target later than the menu bar or the capsule, so it wins.
                let translationLanguage = command?.language ?? recording.translationLanguage
                let source = command?.text ?? raw
                let recognized = recording.settings.chineseScript?.convert(source, language: language) ?? source
                let lightlyCleaned = TranscriptCleaner.clean(recognized, language: language)
                let trigger = recording.settings.modes.match(transcript: lightlyCleaned)
                let mode = trigger?.mode ?? recording.mode
                let writingSettings = recording.settings.applying(mode).cleanupSettings
                let cleanup = writingSettings.cleanup
                let tone = writingSettings.tone(for: AppCategory(bundleID: appBundleID).style)
                let base = cleanup == .none ? recognized.trimmingCharacters(in: .whitespacesAndNewlines) : lightlyCleaned
                let cleaned = trigger.flatMap { [$0.mode].match(transcript: base)?.transcript } ?? base
                let sharesContext = recording.settings.sharesContext(startedIn: recording.mode, trigger: trigger?.mode)
                if !sharesContext { context?.cancel() }
                let heard = VocabularyProcessor.correctedCommands(entries, in: cleaned)
                let digits = recording.settings.writesNumbersAsDigits
                var spoken = language == nil || language?.hasPrefix("en") == true ? VoiceCommands.apply(heard.text, digits: digits) : heard.text
                if digits { spoken = LocalizedSpokenNumbers.apply(spoken, language: language) }
                let english = TranscriptCleaner.isEnglish(spoken, language: language)
                let format = recording.format.flatMap { self.formatIfPossible(self.requested($0, by: spoken), english: english, settings: writingSettings) }
                var styledFormat: DictationFormat?
                if let format {
                    self.statusMessage = L10n.tr("Formatting with %@…", String(writingSettings.localizedNotesModelName))
                    let editContext = sharesContext ? await context?.value(within: .seconds(1)) : nil
                    let formatted = await TranscriptPolisher.polish(spoken, settings: writingSettings, vocabulary: hints, context: editContext,
                                                                    instructions: mode?.instructions ?? "", format: format)
                    try Task.checkCancellation()
                    guard self.generation == token else { return }
                    if formatted == nil, format.category == .email, let email = EmailDictation.compose(spoken) {
                        spoken = email
                    } else if formatted == nil {
                        ToastWindow.shared.show(Toast(title: L10n.tr("Pasted without formatting"), message: L10n.tr("%@ didn’t return a usable edit, so the cleaned dictation was used.", String(writingSettings.localizedNotesModelName)), systemImage: "text.badge.xmark"))
                    } else {
                        styledFormat = format
                    }
                    spoken = StyleFormatter.apply(tone, to: formatted ?? spoken)
                    Logger(subsystem: "org.betterwispr.app", category: "DictationTiming").notice("Formatting completed: category=\(format.category.rawValue, privacy: .public) accepted=\(formatted != nil)")
                } else if english, let email = EmailDictation.compose(spoken) {
                    spoken = email
                } else if english, cleanup == .medium, MeetingNotesGenerator.availability(settings: writingSettings) == .available {
                    self.statusMessage = L10n.tr("Editing with %@…", String(writingSettings.localizedNotesModelName))
                    let editStarted = ContinuousClock.now
                    let editContext = sharesContext ? await context?.value(within: .seconds(1)) : nil
                    let prepared = trigger == nil && command == nil ? pieces.map { Self.prepared($0, settings: recording.settings, entries: entries, language: language) } : []
                    let ahead = streamed.flatMap { $0.editSettings == writingSettings ? $0.edits : nil } ?? [:]
                    let instructions = mode?.instructions ?? ""
                    let (polished, reused) = await StreamedDictation.edit(spoken, pieces: prepared, ahead: ahead, editingPiece: {
                        await TranscriptPolisher.polish($0, settings: writingSettings, vocabulary: hints, context: editContext, instructions: instructions, laysOutLists: false)
                    }, editingWhole: {
                        await TranscriptPolisher.polish($0, settings: writingSettings, vocabulary: hints, context: editContext, instructions: instructions)
                    }, layingOut: {
                        await TranscriptPolisher.layOutList($0, of: spoken, settings: writingSettings, instructions: instructions)
                    })
                    Logger(subsystem: "org.betterwispr.app", category: "DictationTiming").notice("Editing completed: elapsed=\(String(describing: editStarted.duration(to: .now)), privacy: .public) pieces=\(prepared.count) reused=\(reused) accepted=\(polished != nil)")
                    try Task.checkCancellation()
                    guard self.generation == token else { return }
                    spoken = StyleFormatter.apply(tone, to: polished ?? spoken)
                } else if english {
                    spoken = StyleFormatter.apply(tone, to: spoken)
                }
                let (corrected, fixes) = VocabularyProcessor.corrected(entries, in: spoken)
                let text = writingSettings.removeFinalPeriod ? StyleFormatter.removingFinalPeriod(from: corrected) : corrected
                guard !text.isEmpty else { self.noSpeechHeard(); return }
                transcribed = true
                self.forgetFailedDictation(recording)
                var transcript = Transcript(text: text, rawText: raw, duration: audio.duration,
                                            modelName: model.name, language: language ?? "auto",
                                            appBundleID: appBundleID, vocabularyFixes: fixes + heard.fixes + recognitionFixes)
                if let translationLanguage {
                    self.pendingTranslationSource = writingSettings.saveHistory ? transcript : nil
                    defer {
                        if self.generation == token { self.pendingTranslationSource = nil }
                    }
                    do {
                        transcript = try await self.translatedTranscript(transcript, to: translationLanguage,
                                                                          settings: recording.settings, token: token)
                    } catch is TranslationDeclined {
                        // Declining the remote provider delivers the original dictation.
                    } catch {
                        guard self.generation == token, !Task.isCancelled else { return }
                        self.showTranslationFailure(transcript, language: translationLanguage, error: error, save: writingSettings.saveHistory)
                        return
                    }
                    guard self.generation == token, !Task.isCancelled else { return }
                }
                self.activeRecording = nil
                let output = transcript.text
                self.partialTranscript = output
                self.telemetry.record(.dictationCompleted(duration: audio.duration,
                                                          wordCount: text.split { $0.isWhitespace }.count,
                                                          engine: model.engine, modelID: model.id,
                                                          formatting: format != nil))
                var persistenceWarning: String?
                if writingSettings.saveHistory && self.settings.saveHistory {
                    do { try self.addToHistory(transcript) } catch { persistenceWarning = error.localizedDescription }
                }
                let returnDelay = translationLanguage == nil && recording.settings.sendsAfterPaste && !recording.holdsBackReturn ? recording.settings.sendDelay : nil
                let paste = FocusedAppIntegration(keepsCopy: writingSettings.copyToClipboard, expectedFocus: recording.targetElement,
                                                  expectedWindow: recording.targetWindow, returnsToTarget: writingSettings.returnToStartingWindow)
                let integration: (any TextOutputIntegration)? = writingSettings.autoPaste
                    ? paste : writingSettings.copyToClipboard ? ClipboardIntegration() : nil
                let continues = recording.continuesIn != nil && recording.continuesIn == recording.target?.processIdentifier
                self.continuesIn = nil
                let addsTrailingSpace = writingSettings.autoPaste && writingSettings.appendTrailingSpace
                let delivered = TextJoin.pasted(output, joining: continues && !self.earlierPasteEndsInSpace, addsTrailingSpace: addsTrailingSpace)
                self.earlierPasteEndsInSpace = addsTrailingSpace && delivered.last?.isWhitespace == true
                var approved = true
                if DictationLimits.asksBeforePasting(duration: audio.duration, autoPaste: writingSettings.autoPaste) {
                    approved = await self.confirmPaste(duration: audio.duration, app: recording.target?.localizedName) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(delivered, forType: .string)
                    }
                    guard self.generation == token else { return }
                    self.phase = .transcribing
                }
                let result = approved ? try await integration?.deliver(delivered, to: recording.target) : OutputResult.copied
                Logger(subsystem: "org.betterwispr.app", category: "DictationTiming").notice("Dictation delivered: sinceStop=\(String(describing: recording.stoppedAt.duration(to: .now)), privacy: .public)")
                guard self.generation == token else { return }
                if result == .copiedForManualPaste && !AXIsProcessTrusted() { self.fail(.pasteBlocked) }
                else if result == .copiedForManualPaste {
                    self.statusMessage = ""
                    self.present(.unpasted(output), for: Self.unpastedCardSeconds)
                    self.playFeedback(.attention)
                } else {
                    self.statusMessage = ""
                    switch result {
                    case .pasted:
                        self.phase = .idle
                        let styleFormat = styledFormat
                        let learnsStyle = styleFormat?.rules != nil && writingSettings.saveHistory
                        let watchCorrections = { [weak self] in
                            guard translationLanguage == nil, writingSettings.learnCorrections || learnsStyle,
                                  let app = recording.target else { return }
                            self?.correctionWatcher.watch(output, in: app) { [weak self] original, edited in
                                if writingSettings.learnCorrections { self?.learn(from: original, to: edited) }
                                if learnsStyle, let styleFormat { self?.rememberStyle(edited, replacing: original, for: styleFormat.category) }
                            }
                        }
                        if let returnDelay, let app = recording.target {
                            self.pressSendKey(in: app, after: returnDelay, using: paste, otherwise: watchCorrections)
                        } else {
                            watchCorrections()
                        }
                    case .copied: self.present(.completed(L10n.tr("Copied to clipboard")), for: 1.6)
                    case nil: self.present(.completed(L10n.tr("Transcript ready")), for: 1.6)
                    case .copiedForManualPaste: break
                    }
                }
                if let persistenceWarning { self.statusMessage = L10n.tr("History could not be saved: %@", String(persistenceWarning)) }
            } catch {
                guard self.generation == token else { return }
                (self.provider as? APISpeechProvider)?.discardLiveUpload()
                var failure = DictationFailure(title: L10n.tr("Couldn’t transcribe."), message: error.localizedDescription)
                if !transcribed {
                    self.keepFailedDictation(recording)
                    failure.message += L10n.tr(" You can try this same recording again.")
                }
                self.telemetry.record(.transcriptionFailed(TelemetryErrorCode.classify(error)))
                self.fail(failure)
            }
        }
    }

    private func translatedTranscript(_ source: Transcript, to language: String, settings: AppSettings, token: UUID) async throws -> Transcript {
        var translationSettings = settings
        if let selection = settings.translationSelection {
            translationSettings.notesSelection = selection
        } else {
            translationSettings.notesSelection = .apple
            if DictationTranslator.problem(for: language, settings: translationSettings) != nil, BuiltInModel.isInstalled() {
                translationSettings.notesSelection = .builtIn
            }
        }
        if case .cli(let cli) = translationSettings.notesSelection {
            _ = await cli.locateExecutable()
            try Task.checkCancellation()
            guard generation == token else { throw CancellationError() }
        }
        if let problem = DictationTranslator.problem(for: language, settings: translationSettings) {
            throw MeetingNotesError.unavailable(problem)
        }
        // Only a provider that sends the text off this Mac asks first; Ollama runs on this Mac.
        let destination: String? = switch translationSettings.notesSelection {
        case .connection(let id): translationSettings.notesConnections.first { $0.id == id }?.endpoint
        case .cli(let cli): cli.name
        case .apple, .builtIn, .ollama: nil
        }
        if let destination {
            let approved = await withCheckedContinuation { continuation in
                ask(.translate(destination: destination)) { continuation.resume(returning: $0) }
            }
            try Task.checkCancellation()
            guard generation == token else { throw CancellationError() }
            phase = .transcribing
            guard approved else { throw TranslationDeclined() }
        }

        let name = L10n.locale.localizedString(forIdentifier: language) ?? language
        statusMessage = L10n.tr("Translating to %@…", name)
        let started = ContinuousClock.now
        let output: String
        do {
            output = try await translateDictation(source.text, language, translationSettings)
        } catch where settings.translationSelection == nil && translationSettings.notesSelection == .apple
            && DictationTranslator.isUnsupportedAppleLanguage(error) && BuiltInModel.isInstalled() {
            try Task.checkCancellation()
            guard generation == token else { throw CancellationError() }
            translationSettings.notesSelection = .builtIn
            output = try await translateDictation(source.text, language, translationSettings)
        }
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        Logger(subsystem: "org.betterwispr.app", category: "DictationTiming").notice("Translation completed: elapsed=\(String(describing: started.duration(to: .now)), privacy: .public)")
        var result = source
        result.translation = DictationTranslation(sourceText: source.text, targetLanguage: language)
        result.text = output
        return result
    }

    private func showTranslationFailure(_ transcript: Transcript, language: String, error: any Error, save: Bool) {
        continuesIn = nil
        partialTranscript = transcript.text
        var message = error.localizedDescription
        if save && settings.saveHistory {
            do { try addToHistory(transcript) }
            catch { message += " " + L10n.tr("History could not be saved: %@", String(error.localizedDescription)) }
        }
        failedTranslation = (transcript, language, message)
        statusMessage = message
        phase = .translationFailed
        playFeedback(.attention)
    }

    func retryTranslation() {
        guard phase == .translationFailed, let recovery = failedTranslation else { return }
        let token = UUID()
        generation = token
        phase = .transcribing
        operation = Task { [weak self] in
            guard let self else { return }
            let result: Transcript
            do {
                result = try await self.translatedTranscript(recovery.transcript, to: recovery.language,
                                                             settings: self.settings, token: token)
            } catch is TranslationDeclined {
                guard self.generation == token, !Task.isCancelled else { return }
                self.partialTranscript = recovery.transcript.text
                self.statusMessage = recovery.message
                self.phase = .translationFailed
                return
            } catch {
                guard self.generation == token, !Task.isCancelled else { return }
                self.showTranslationFailure(recovery.transcript, language: recovery.language, error: error, save: false)
                return
            }
            guard self.generation == token, !Task.isCancelled else { return }
            self.partialTranscript = result.text
            self.failedTranslation = nil
            var persistenceWarning: String?
            if self.settings.saveHistory, let index = self.history.firstIndex(of: recovery.transcript) {
                let original = self.history[index]
                self.history[index] = result
                do { try self.persist() } catch {
                    self.history[index] = original
                    persistenceWarning = error.localizedDescription
                }
            }
            do {
                _ = try await ClipboardIntegration().deliver(result.text, to: nil)
            } catch {
                guard self.generation == token, !Task.isCancelled else { return }
                self.statusMessage = error.localizedDescription
                self.present(.failed(DictationFailure(title: L10n.tr("Couldn’t copy the translation"),
                                                     message: error.localizedDescription)), for: 6)
                return
            }
            self.statusMessage = persistenceWarning.map { L10n.tr("History could not be saved: %@", $0) } ?? ""
            self.present(.completed(L10n.tr("Copied to clipboard")), for: 1.6)
        }
    }

    /// The format when it can run; otherwise tells the user why this dictation gets the usual cleanup.
    private func formatIfPossible(_ format: DictationFormat, english: Bool, settings: AppSettings) -> DictationFormat? {
        guard settings.notesSelection.formats else {
            ToastWindow.shared.show(Toast(title: Self.formatProviderMissing.title, message: Self.formatProviderMissing.message, systemImage: "exclamationmark.triangle", isError: true,
                                          action: Toast.Action(title: L10n.tr("Open Style")) { [weak self] in
                                              self?.selectedPage = .style
                                              self?.onShowDashboard?()
                                          }))
            return nil
        }
        let reason: String
        if format.rules == nil {
            reason = L10n.tr("Dictate and format has no layout for this app yet. This dictation got the usual cleanup.")
        } else if !english {
            reason = L10n.tr("Dictate and format works in English. This dictation got the usual cleanup.")
        } else if case .unavailable(let why) = MeetingNotesGenerator.availability(settings: settings) {
            reason = L10n.tr("%@ Until then, Dictate and format gives the usual cleanup.", String(why))
        } else {
            return format
        }
        ToastWindow.shared.show(Toast(title: L10n.tr("Not formatted"), message: reason, systemImage: "exclamationmark.triangle"))
        return nil
    }

    static var formatProviderMissing: DictationFailure {
        DictationFailure(title: L10n.tr("Connect a provider to format."),
                         message: L10n.tr("Dictate and format needs Claude Code, Codex, an API connection or Ollama. Choose one as the cleanup provider in Style."))
    }

    /// An email format when the dictation asks for an email in an app without its own email, chat or prompt layout.
    private func requested(_ format: DictationFormat, by spoken: String) -> DictationFormat {
        guard [.other, .documents].contains(format.category), EmailDictation.isRequest(spoken) else { return format }
        return DictationFormat(category: .email, examples: styleExamples?.recent(for: .email) ?? [])
    }

    func cancelRecording() {
        guard isBusy else { return }
        Logger(subsystem: "org.betterwispr.app", category: "Dictation").notice("Dictation cancelled: recording=\(self.phase == .recording)")
        let recovery = failedTranslation
        let recoverable: DictationRecording?
        if phase == .recording, let audio = try? recorder.stop() {
            let recording = sessionRecording(audio)
            recoverable = audio.hasSpeech ? recording : nil
        } else {
            recoverable = activeRecording
        }
        discardRecording()
        if let recovery {
            failedTranslation = recovery
            partialTranscript = recovery.transcript.text
            statusMessage = recovery.message
            phase = .translationFailed
            return
        }
        cancelledRecording = recoverable
        present(.cancelled, for: Self.cancellationSeconds)
        playFeedback(.cancelled)
    }

    /// The format for a Dictate and format session, from the target app or its web page, with the user's newest examples there.
    private var dictationFormat: DictationFormat? {
        guard formatsDictation else { return nil }
        let category = AppCategory(bundleID: targetApplication?.bundleIdentifier, url: targetURL)
        return DictationFormat(category: category, examples: styleExamples?.recent(for: category) ?? [])
    }

    private func sessionRecording(_ audio: RecordedAudio) -> DictationRecording {
        let recording = DictationRecording(audio: audio, model: selectedModel, settings: settings, vocabulary: vocabulary,
                                           target: targetApplication, targetElement: targetElement, targetWindow: targetWindow, mode: writingMode,
                                           format: dictationFormat, context: dictationContext.take(),
                                           holdsBackReturn: holdsBackReturn || targetKeystroke == nil, continuesIn: continuesIn)
        recording.translationLanguage = recordingTranslationLanguage
        recording.suppressesVoiceTranslation = suppressesVoiceTranslation
        return recording
    }

    /// Reports a recording that capture cut short, keeping any speech that reached the file so it can be transcribed.
    func recordingInterrupted(by error: any Error, title: String, translationLanguage: String? = nil,
                              suppressesVoiceTranslation: Bool = false) {
        var failure = DictationFailure(title: title, message: error.localizedDescription)
        if let audio = (error as? RecordingInterruption)?.audio {
            let recording = sessionRecording(audio)
            recording.translationLanguage = translationLanguage
            recording.suppressesVoiceTranslation = suppressesVoiceTranslation
            if audio.hasSpeech {
                keepFailedDictation(recording)
                failure.message += L10n.tr(" You can try this same recording again.")
            }
        }
        fail(failure)
    }

    private func ask(_ question: DictationQuestion, answer: @escaping (Bool) -> Void) {
        pendingAnswer = answer
        statusMessage = ""
        phase = .asking(question)
        playFeedback(.attention)
    }

    func answerQuestion(_ approved: Bool) {
        pendingAnswer.take()?(approved)
    }

    /// Waits for approval to paste; `copyInstead` runs right away on "no", since a resumed task wouldn't run if the app is quitting.
    func confirmPaste(duration: TimeInterval, app: String?, copyInstead: @escaping () -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            ask(.paste(duration: duration, app: app)) { approved in
                if !approved { copyInstead() }
                continuation.resume(returning: approved)
            }
        }
    }

    /// Preserves unfinished dictation in History when the app quits and history is enabled.
    func keepDictationForQuit() {
        var savedSource = false
        if let source = pendingTranslationSource.take(), settings.saveHistory,
           !history.contains(where: { $0.id == source.id }) {
            do {
                try addToHistory(source)
                savedSource = true
            }
            catch {
                Logger(subsystem: "org.betterwispr.app", category: "Dictation").error("Couldn’t save the translation source at quit.")
            }
        }
        if phase.isAsking {
            answerQuestion(false)
        } else if phase == .recording, let recorded = recorder.stopSalvaging() {
            defer { try? FileManager.default.removeItem(at: recorded.url) }
            if recorded.hasSpeech { keepAtQuit(recorded.url) }
        } else if !savedSource, let recording = activeRecording, recording.keptURL == nil {
            keepAtQuit(recording.audio.url)
        }
    }

    private func keepAtQuit(_ audio: URL) {
        guard settings.saveHistory else { return }
        do { try failedDictationStore.keep(audio) } catch {
            Logger(subsystem: "org.betterwispr.app", category: "FailedDictations").error("Couldn’t keep a dictation at quit: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Transcribes the failed dictation again with the speech model selected now, or starts a new dictation when none is kept.
    func retryFailure() {
        guard !isBusy, let recording = failedRecording else { toggleRecording(); return }
        failedRecording = nil
        cancelledRecording = nil
        generation = UUID()
        isHeldSession = false
        recording.model = selectedModel
        recording.uploadApproved = true
        transcribe(recording)
    }

    /// Keeps a recording that failed to transcribe, in memory for Try again and, when history is on, on disk for History.
    private func keepFailedDictation(_ recording: DictationRecording) {
        failedRecording = recording
        guard recording.keptURL == nil, settings.saveHistory else { return }
        do {
            recording.keptURL = try failedDictationStore.keep(recording.audio.url)
        } catch {
            Logger(subsystem: "org.betterwispr.app", category: "FailedDictations").error("Couldn’t keep a failed dictation: \(error.localizedDescription, privacy: .public)")
        }
        failedDictations = failedDictationStore.list()
    }

    private func forgetFailedDictation(_ recording: DictationRecording) {
        guard let kept = recording.keptURL else { return }
        recording.keptURL = nil
        failedDictationStore.remove(kept)
        failedDictations = failedDictationStore.list()
    }

    /// Applies the store's limits and Keep history's age limit, which waits while the clock is untrusted as it does for dictations.
    private func pruneFailedDictations() {
        var clock = settings.historyClock
        let trusted = clock.observe(.now, newestDictation: history.map(\.createdAt).max())
        failedDictationStore.prune(notBefore: trusted ? settings.historyRetention.cutoff() : nil)
        failedDictations = failedDictationStore.list()
    }

    /// Deletes all kept audio and the kept URL a failure card would reuse, while Save history is off or after Clean now; a failure card's Try again still has its temporary recording.
    private func deleteKeptAudio() {
        failedDictationStore.removeAll()
        failedDictations = failedDictationStore.list()
        for recording in [activeRecording, cancelledRecording, failedRecording] { recording?.keptURL = nil }
    }

    /// Opens a kept recording on the Transcribe page and deletes it once its transcript is saved.
    func transcribeFailedDictation(_ item: FailedDictation) {
        selectedPage = .transcribe
        transcribe(file: item.url) { [weak self] in self?.deleteFailedDictation(item) }
    }

    func revealFailedDictation(_ item: FailedDictation) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func deleteFailedDictation(_ item: FailedDictation) {
        if failedRecording?.keptURL == item.url { failedRecording = nil }
        failedDictationStore.remove(item.url)
        failedDictations = failedDictationStore.list()
    }

    func undoCancellation() {
        guard canUndoCancellation, let recording = cancelledRecording else { return }
        cancelledRecording = nil
        generation = UUID()
        isHeldSession = false
        transcribe(recording)
    }

    /// Immediate cleanup for failures and quitting; only user cancellation offers Undo.
    func discardRecording() {
        answerQuestion(false)
        generation = UUID()
        sendKeystroke = nil
        pendingReturn?.cancel()
        pendingReturn = nil
        pendingNotSent = nil
        acceptanceCheck?.task?.cancel()
        acceptanceCheck = nil
        shortcutPressedAt = nil
        heldTrigger = nil
        correctionWatcher.stop()
        dictationContext.take()?.cancel()
        pieceEdits?.tasks.values.forEach { $0.cancel() }
        pieceEdits = nil
        operation?.cancel()
        operation = nil
        ticker?.cancel()
        ticker = nil
        warmUp?.cancel()
        provider?.cancel()
        recorder.cancel()
        endLivePreview()
        activeRecording = nil
        cancelledRecording = nil
        failedRecording = nil
        failedTranslation = nil
        pendingTranslationSource = nil
        recordingTranslationLanguage = nil
        suppressesVoiceTranslation = false
        feedbackSound?.stop()
        // A cancelled preparation may leave a partially loaded provider; load cleanly next time.
        if loading == nil, phase == .transcribing || preparedModelID == nil {
            provider = nil
            preparedModelID = nil
        }
        voiceLevels = VoiceLevels()
        partialTranscript = ""
        phase = .idle
        statusMessage = L10n.tr("Cancelled.")
    }

    private func prepare(_ model: SpeechModel, language: String? = nil) async throws {
        let language = language ?? settings.language
        try model.connection?.validateLanguage(language)
        if model.engine == .apple {
            try AppleSpeechProvider.checkAvailability(language: language == "auto" ? nil : language)
        }
        let token = generation
        if preparedModelID != model.id || provider == nil { try await load(model).value }
        warmUp?.cancel()
        await warmUp?.value
        try Task.checkCancellation()
        guard generation == token, let provider else { throw CancellationError() }
        observe(provider, token: token)
    }

    /// Loads an installed model once, sharing the in-flight load so a cancelled dictation never discards it.
    @discardableResult
    private func load(_ model: SpeechModel) -> Task<Void, any Error> {
        if let loading, loading.id == model.id { return loading.task }
        let next = model.makeProvider()
        preparedModelID = nil
        provider = next
        let task = Task { [weak self] in
            defer { if self?.provider === next { self?.loading = nil } }
            try await next.prepare(model: model, download: false)
            guard let self, self.provider === next else { throw CancellationError() }
            self.preparedModelID = model.id
            self.scheduleIdleUnload()
        }
        loading = (model.id, task)
        return task
    }

    var isSpeechModelLoaded: Bool { provider != nil }

    /// Releases the speech model once it sits unused for the idle period chosen in Settings; the next dictation loads it again.
    func scheduleIdleUnload(after delay: Duration? = nil) {
        idleUnload?.cancel()
        guard let idle = settings.unloadModelWhenIdle.delay, !isBusy else { return }
        idleUnload = Task { [weak self] in
            try? await Task.sleep(for: delay ?? idle)
            guard let self, !Task.isCancelled, !self.isBusy, self.loading == nil else { return }
            self.warmUp?.cancel()
            self.provider?.cancel()
            self.provider = nil
            self.preparedModelID = nil
        }
    }

    /// Loads the selected local model, unless idle with `reloading` off, and when idle transcribes a second of quiet noise and discards the text.
    private func warmUpSelectedModel(after delay: Duration = .zero, reloading: Bool = true) {
        let model = selectedModel
        guard model.supportsSyntheticWarmUp, isModelInstalled(model) else { return }
        guard !isBusy else {
            if preparedModelID != model.id { load(model) }
            return
        }
        warmUp?.cancel()
        warmUp = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.selectedModel.id == model.id else { return }
            if self.preparedModelID != model.id {
                guard reloading else { return }
                try? await self.load(model).value
            }
            guard !Task.isCancelled, !self.isBusy, self.preparedModelID == model.id, let provider = self.provider,
                  let clip = try? WarmUpClip.url() else { return }
            let started = ContinuousClock.now
            let finished = (try? await provider.transcribe(audioURL: clip, language: nil, vocabulary: [])) != nil
            Logger(subsystem: "org.betterwispr.app", category: "DictationTiming").notice("Warm-up \(finished ? "completed" : "stopped", privacy: .public): model=\(model.id, privacy: .public) elapsed=\(String(describing: started.duration(to: .now)), privacy: .public)")
        }
    }

    /// Loads the dictation editing model while the user speaks, unless the recording ends within 450 ms.
    private func warmUpNotesModel(token: UUID) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, self.generation == token, self.phase == .recording else { return }
            let settings = self.settings.applying(self.writingMode).cleanupSettings
            guard settings.cleanup == .medium, settings.language == "auto" || settings.language.hasPrefix("en"),
                  MeetingNotesGenerator.availability(settings: settings) == .available else { return }
            await MeetingNotesGenerator.warmUp(settings: settings)
        }
    }

    /// Starts reading screen context when Parakeet with the phrase booster can spell names from it or Medium cleanup can show it, with the clipboard, to an available notes model.
    private func captureContext(for settings: AppSettings) -> Task<DictationContext, Never>? {
        guard settings.useScreenContext else { return nil }
        let showsNotesModel = settings.cleanup == .medium && MeetingNotesGenerator.availability(settings: settings.cleanupSettings) == .available
        guard showsNotesModel || spellsScreenNames(with: selectedModel, settings: settings) else { return nil }
        return targetApplication.map { DictationContext.capture(from: $0, recognizingScreen: settings.recognizeScreenText, readingClipboard: showsNotesModel) }
    }

    private func spellsScreenNames(with model: SpeechModel, settings: AppSettings) -> Bool {
        let language = settings.language
        return settings.usePhraseBooster && phraseBoosterInstalled && model.engine == .parakeet && model.languages?.contains("en") == true
            && (language == "auto" || language.hasPrefix("en"))
    }

    private func observe(_ provider: any SpeechProvider, token: UUID) {
        provider.onPartialTranscript = { [weak self] text in
            guard let self, self.generation == token, self.phase == .transcribing else { return }
            self.partialTranscript = text
        }
    }

    /// Downloads a local model beside dictation, then switches to it unless the user chose another model meanwhile.
    func installModel(_ model: SpeechModel) {
        guard !isInstalling, model.requiresModelDownload else { return }
        let installer = model.makeProvider()
        let selection = settings.selectedModelID
        install(id: model.id, name: model.localizedName) { report in
            installer.onProgress = report
            try await installer.prepare(model: model, download: true)
        } completion: { [weak self] in
            guard let self else { return }
            installer.onProgress = nil
            let boosterNote = model.engine == .parakeet && !self.phraseBoosterInstalled
                ? L10n.tr(" The phrase booster didn’t download. Get it in Vocabulary.") : ""
            if self.settings.selectedModelID == selection, !self.isBusy {
                self.selectModel(model, prepared: installer)
                self.statusMessage = L10n.tr("%@ is ready for offline dictation.%@", String(model.localizedName), String(boosterNote))
            } else {
                self.statusMessage = L10n.tr("%@ is installed. Choose Use in Models to switch to it.%@", String(model.localizedName), String(boosterNote))
            }
        }
    }

    func installPhraseBooster() {
        guard !isInstalling else { return }
        install(id: Self.phraseBoosterID, name: L10n.tr("the phrase booster")) { report in
            try await ParakeetProvider.installPhraseBooster { fraction in Task { @MainActor in report(fraction * 0.9) } }
        } completion: { [weak self] in
            self?.statusMessage = L10n.tr("Parakeet now uses your vocabulary to spell names and terms.")
        }
    }

    func installSpeakerDetection() {
        guard !isInstalling else {
            speakerDetectionQueued = installation?.id != Self.speakerDetectionID
            return
        }
        speakerDetectionQueued = false
        install(id: Self.speakerDetectionID, name: L10n.tr("speaker detection")) { report in
            try await SpeakerDetection.install { fraction in Task { @MainActor in report(fraction * 0.9) } }
        } completion: { [weak self] in
            self?.statusMessage = L10n.tr("New meetings will tell the speakers on the call apart.")
        }
    }

    func installBuiltInModel() {
        guard !isInstalling else { return }
        let selection = settings.notesSelection
        install(id: Self.builtInModelID, name: BuiltInModel.displayName) { report in
            try await BuiltInModel.install { fraction in Task { @MainActor in report(fraction * 0.9) } }
        } completion: { [weak self] in
            guard let self else { return }
            if self.settings.notesSelection == selection, self.meetings.runs.isEmpty {
                self.selectNotesModel(.builtIn)
                self.statusMessage = L10n.tr("%@ now writes meeting notes on this Mac.", String(BuiltInModel.displayName))
            } else {
                self.statusMessage = L10n.tr("%@ is installed. Choose it as the notes provider in Models.", String(BuiltInModel.displayName))
            }
        }
    }

    func removeBuiltInModel() {
        guard !isInstalling, canEditConnections else { return }
        Task {
            do {
                try await BuiltInModel.remove()
                telemetry.record(.modelUninstalled(Self.builtInModelID))
            } catch {
                statusMessage = L10n.tr("Couldn’t remove %@: %@", String(BuiltInModel.displayName), String(error.localizedDescription))
            }
            refreshModels()
        }
    }

    func cancelInstallation() {
        installTask?.cancel()
        installation = nil
        speakerDetectionQueued = false
        statusMessage = L10n.tr("Download cancelled.")
    }

    private func install(
        id: String, name: String,
        _ work: @escaping @MainActor (_ report: @escaping @MainActor @Sendable (Double) -> Void) async throws -> Void,
        completion: @escaping @MainActor () -> Void
    ) {
        let next = ModelInstallation(id: id)
        installation = next
        statusMessage = L10n.tr("Downloading %@…", String(name))
        let report: @MainActor @Sendable (Double) -> Void = { [weak self] progress in
            guard let self, let current = self.installation, current.token == next.token else { return }
            self.installation?.progress = max(current.progress, min(1, progress))
        }
        let previous = installTask
        installTask = Task { [weak self] in
            await previous?.value
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Downloading \(name)")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try Task.checkCancellation()
                try await work(report)
                guard let self, self.installation?.token == next.token else { return }
                self.installation = nil
                self.installTask = nil
                self.refreshModels()
                self.telemetry.record(.modelInstalled(id))
                completion()
                if self.speakerDetectionQueued { self.installSpeakerDetection() }
            } catch {
                guard let self, self.installation?.token == next.token else { return }
                self.installTask = nil
                self.speakerDetectionQueued = false
                self.refreshModels()
                self.installation?.failure = error.localizedDescription
                self.statusMessage = L10n.tr("Couldn’t download %@: %@", String(name), String(error.localizedDescription))
            }
        }
    }

    func selectModel(_ model: SpeechModel, prepared: (any SpeechProvider)? = nil) {
        guard !isBusy else { return }
        settings.selectedModelID = model.id
        provider?.cancel()
        loading?.task.cancel()
        provider = prepared
        preparedModelID = prepared == nil ? nil : model.id
        loading = nil
        saveSettings()
        warmUpSelectedModel()
        scheduleIdleUnload()
    }

    func isModelInstalled(_ model: SpeechModel) -> Bool {
        _ = modelRevision
        return !model.requiresModelDownload || installedModelIDs.contains(model.id)
    }

    /// Whether Apple on-device recognition supports the current language on this Mac.
    var appleSpeechAvailable: Bool {
        (try? AppleSpeechProvider.checkAvailability(language: settings.language == "auto" ? nil : settings.language)) != nil
    }

    var canEditConnections: Bool { !isBusy && meetings.runs.isEmpty && transcriptions.job == nil }

    func saveConnection(_ connection: SpeechConnection, key: String?, forNotes: Bool = false) throws {
        guard canEditConnections else { throw SpeechError.busy }
        _ = try connection.validatedURL()
        let keys = forNotes ? SpeechAPIKeyStore.notes : SpeechAPIKeyStore()
        let previousKey = try keys.read(for: connection)
        let newKey = key ?? previousKey ?? ""
        try connection.validateAPIKey(newKey)
        let previous = settings
        var connections = forNotes ? settings.notesConnections : settings.speechConnections
        let oldConnection = connections.first { $0.id == connection.id }
        try keys.save(newKey, for: connection)
        if let index = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[index] = connection
        } else {
            connections.append(connection)
        }
        if forNotes { settings.notesConnections = connections } else { settings.speechConnections = connections }
        if forNotes, let oldConnection, oldConnection.keychainAccount != connection.keychainAccount { settings.deselectNotesConnection(connection.id) }
        if !forNotes, let oldConnection, oldConnection.keychainAccount != connection.keychainAccount,
           settings.selectedModelID == connection.speechModel.id {
            settings.selectedModelID = "apple"
        }
        do { try persist() }
        catch {
            settings = previous
            try keys.save(previousKey ?? "", for: connection)
            throw error
        }
        meetings.notesSettings = settings
        if !forNotes, previous.selectedModelID == connection.speechModel.id {
            provider?.cancel()
            loading?.task.cancel()
            provider = nil
            preparedModelID = nil
            loading = nil
        }
        if let oldConnection, oldConnection.keychainAccount != connection.keychainAccount {
            do { try keys.save("", for: oldConnection) }
            catch { statusMessage = L10n.tr("Connection saved, but its previous Keychain entry could not be removed: %@", String(error.localizedDescription)) }
        }
    }

    func deleteConnection(_ connection: SpeechConnection, forNotes: Bool = false) throws {
        guard canEditConnections else { throw SpeechError.busy }
        let keys = forNotes ? SpeechAPIKeyStore.notes : SpeechAPIKeyStore()
        let previousKey = try keys.read(for: connection)
        let previous = settings
        try keys.save("", for: connection)
        if forNotes {
            settings.notesConnections.removeAll { $0.id == connection.id }
            settings.deselectNotesConnection(connection.id)
        } else {
            settings.speechConnections.removeAll { $0.id == connection.id }
            if settings.selectedModelID == connection.speechModel.id { settings.selectedModelID = "apple" }
        }
        do { try persist() }
        catch {
            settings = previous
            try keys.save(previousKey ?? "", for: connection)
            throw error
        }
        meetings.notesSettings = settings
        if !forNotes {
            provider?.cancel()
            loading?.task.cancel()
            provider = nil
            preparedModelID = nil
            loading = nil
            warmUpSelectedModel()
        }
    }

    private func refreshModels() {
        installedModelIDs = Set(models.filter { WhisperKitProvider.isInstalled($0) || ParakeetProvider.isInstalled($0) || CohereProvider.isInstalled($0) }.map(\.id))
        phraseBoosterInstalled = ParakeetProvider.isPhraseBoosterInstalled()
        speakerDetectionInstalled = SpeakerDetection.isInstalled()
        meetings.builtInModelInstalled = BuiltInModel.isInstalled()
        modelRevision += 1
    }

    func copyTranscript(_ transcript: Transcript) {
        copyText(transcript.text)
    }

    func copyLatestTranscript() { copyText(partialTranscript) }

    func copyText(_ text: String) {
        Task {
            do { ToastWindow.shared.show(Toast(try await ClipboardIntegration().deliver(text, to: nil))) }
            catch { ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t copy"), error)) }
        }
    }

    /// Adds a dictation and deletes what retention no longer keeps; a failed save deletes nothing and keeps the dictation for the next save.
    func addToHistory(_ transcript: Transcript) throws {
        do { try saveKeeping([transcript] + history) } catch {
            history.insert(transcript, at: 0)
            unsavedDictationIDs.insert(transcript.id)
            throw error
        }
    }

    /// Dictations the chosen retention would delete now.
    func historyRemoved(by retention: HistoryRetention) -> Int {
        var clock = settings.historyClock
        let trusted = clock.observe(.now, newestDictation: history.map(\.createdAt).max())
        return history.count - retention.kept(history, clockIsTrusted: trusted).count
    }

    /// Saves the retention and deletes the dictations it doesn't keep.
    func setHistoryRetention(_ retention: HistoryRetention) {
        guard retention != settings.historyRetention else { return }
        let previous = settings.historyRetention
        settings.historyRetention = retention
        do {
            let trusted = try saveKeeping(history)
            if !trusted, retention.kept(history).count < history.count {
                ToastWindow.shared.show(Toast(title: L10n.tr("Keep history saved"), message: L10n.tr("This Mac’s date moved ahead since the last dictation, so older ones stay for at least a day."),
                                              systemImage: "clock"))
            }
            pruneFailedDictations()
        } catch {
            settings.historyRetention = previous
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t change history retention"), error))
        }
    }

    /// Applies a saved limit at launch and says what it removed; paused while Save history is off and never run on an unreadable workspace.
    func pruneHistoryAtLaunch() {
        guard storageIsReadable, settings.saveHistory, settings.historyRetention != .forever else { return }
        let before = history.count
        do {
            try saveKeeping(history)
            if history.count < before { ToastWindow.shared.show(Toast(pruned: before - history.count, by: settings.historyRetention)) }
        } catch {
            if settings.historyRetention.kept(history).count < before {
                ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t delete older dictations"), error))
            }
        }
        pruneFailedDictations()
    }

    /// Saves `dictations` minus what retention deletes and returns whether the clock was trusted; a failed save changes nothing.
    @discardableResult
    private func saveKeeping(_ dictations: [Transcript]) throws -> Bool {
        let previous = (settings.historyClock, history)
        let trusted = settings.historyClock.observe(.now, newestDictation: history.map(\.createdAt).max())
        history = settings.historyRetention.kept(dictations, clockIsTrusted: trusted)
        do { try persist() } catch {
            (settings.historyClock, history) = previous
            throw error
        }
        return trusted
    }

    func deleteTranscript(_ transcript: Transcript) {
        let previous = history
        history.removeAll { $0.id == transcript.id }
        do {
            try persist()
            ToastWindow.shared.show(Toast(title: L10n.tr("Deleted"), message: L10n.tr("The dictation was removed from history."), systemImage: "trash"))
        } catch {
            history = previous
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t delete dictation"), error))
        }
    }

    /// What Clean now deletes, as the confirmation says it: every saved dictation, or only kept audio when none are left.
    var cleanAllHistoryMessage: String {
        switch history.count {
        case 0: L10n.tr("The audio of failed dictations will be deleted from this Mac. This can’t be undone.")
        case 1: L10n.tr("1 dictation and the audio of failed ones will be deleted from this Mac. This can’t be undone.")
        default: L10n.tr("%ld dictations and the audio of failed ones will be deleted from this Mac. Usage totals and Insights will shrink, because they count saved dictations. This can’t be undone.", history.count)
        }
    }

    /// Deletes every saved dictation and the audio of failed ones right away. Usage totals and Insights shrink with
    /// them, because they count saved dictations; nothing else, such as learned writing examples, is touched.
    func deleteAllHistory() {
        let previous = history
        history = []
        do {
            try persist()
        } catch {
            history = previous
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t clean up history"), error))
            return
        }
        deleteKeptAudio()
        let message = switch previous.count {
        case 0: L10n.tr("The audio of failed dictations was removed from this Mac.")
        case 1: L10n.tr("1 dictation was removed from this Mac.")
        default: L10n.tr("%ld dictations were removed from this Mac.", previous.count)
        }
        ToastWindow.shared.show(Toast(title: L10n.tr("History cleaned"), message: message, systemImage: "trash"))
    }

    func updateTranscript(_ transcript: Transcript, text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != transcript.text, let index = history.firstIndex(where: { $0.id == transcript.id }) else { return }
        let previous = history
        history[index].text = text
        do { try persist() } catch {
            history = previous
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t save edit"), error))
            return
        }
        if settings.learnCorrections, transcript.translation == nil { learn(from: transcript.text, to: text) }
    }

    func restoreOriginal(_ transcript: Transcript) {
        let original = (transcript.translation?.sourceText ?? transcript.rawText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, let index = history.firstIndex(where: { $0.id == transcript.id }), history[index].text != original else { return }
        let previous = history
        history[index].text = original
        history[index].translation = nil
        do { try persist() } catch {
            history = previous
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t restore the original"), error))
        }
    }

    private func learn(from original: String, to edited: String) {
        let candidates = CorrectionLearner.corrections(from: original, to: edited)
        guard !candidates.isEmpty else { return }
        let settings = settings
        Task { [weak self] in
            let reviewed = await CorrectionReviewer.review(candidates, from: original, to: edited, settings: settings)
            self?.learn(reviewed ?? candidates.map { .replacementAndVocabulary(heard: $0.heard, corrected: $0.corrected) })
        }
    }

    private func learn(_ decisions: [CorrectionDecision]) {
        guard settings.learnCorrections else { return }
        let added = CorrectionDecision.entries(for: decisions, in: vocabulary)
        guard !added.isEmpty else { return }
        let previous = vocabulary
        vocabulary += added
        do {
            try persist()
            guard settings.notifyLearnedCorrections else { return }
            let ids = Set(added.map(\.id))
            ToastWindow.shared.show(Toast(title: L10n.tr("Learned %@", String(added.map { "“\($0.replacement.isEmpty ? $0.phrase : $0.replacement)”" }.joined(separator: ", "))),
                                          message: L10n.tr("BetterWispr will spell it this way next time. Manage it in Vocabulary."),
                                          systemImage: "sparkles",
                                          action: Toast.Action(title: L10n.tr("Undo")) { [weak self] in
                                              guard let self else { return }
                                              let learned = vocabulary
                                              vocabulary.removeAll { ids.contains($0.id) }
                                              do { try persist() } catch {
                                                  vocabulary = learned
                                                  ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t undo"), error))
                                              }
                                          }))
        } catch {
            vocabulary = previous
        }
    }

    func addVocabulary(phrase: String, replacement: String) {
        let phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty, phrase.count <= 100, replacement.count <= 100 else {
            statusMessage = L10n.tr("Use a phrase and spelling of at most 100 characters."); return
        }
        guard vocabulary.count < 200 else { statusMessage = L10n.tr("Keep your vocabulary to 200 entries for focused hints."); return }
        guard !vocabulary.contains(where: { $0.phrase.caseInsensitiveCompare(phrase) == .orderedSame }) else {
            statusMessage = L10n.tr("That phrase is already in your vocabulary."); return
        }
        vocabulary.append(VocabularyEntry(phrase: phrase, replacement: replacement))
        saveSettings()
    }

    func deleteVocabulary(_ entry: VocabularyEntry) {
        let previous = vocabulary
        vocabulary.removeAll { $0.id == entry.id }
        do {
            try persist()
            ToastWindow.shared.show(Toast(title: L10n.tr("Deleted"), message: L10n.tr("“%@” was removed from your vocabulary.", String(entry.phrase)), systemImage: "trash"))
        } catch {
            vocabulary = previous
            ToastWindow.shared.show(Toast(failure: L10n.tr("Couldn’t delete word"), error))
        }
    }

    func finishOnboarding() {
        settings.completedOnboardingVersion = Self.onboardingVersion
        settings.onboardingStep = 0
        saveSettings()
    }

    func showOnboarding() {
        settings.completedOnboardingVersion = 0
        settings.onboardingStep = 0
        saveSettings()
    }

    /// Moves 0.1.0's UserDefaults flag into the workspace, honouring it only while that workspace still exists.
    private func migrateLegacyOnboarding() {
        let key = "onboardingCompleted"
        let defaults = UserDefaults.standard
        guard storageIsReadable, defaults.object(forKey: key) != nil else { return }
        if defaults.bool(forKey: key), settings.completedOnboardingVersion == 0,
           FileManager.default.fileExists(atPath: store.stateURL.path) {
            settings.completedOnboardingVersion = Self.onboardingVersion
            guard (try? persist()) != nil else { return }
        }
        defaults.removeObject(forKey: key)
    }

    private func wantsShiftShortcut(for shortcut: DictationShortcut) -> Bool {
        guard settings.sendsAfterPaste, !shortcut.isModifierOnly, !shortcut.usesShift else { return false }
        return ![settings.cancelShortcut, settings.selectedTextShortcut, settings.formatShortcut].compactMap { $0 }.contains {
            $0.keyCode == shortcut.keyCode && $0.modifiers == shortcut.modifiers.union(.shift)
        }
    }

    /// Shift with a dictation shortcut is only taken from other apps while something would send after pasting.
    private func syncShiftShortcut() {
        guard startsServices, !isBusy, pushToTalkShortcuts.contains(where: { $0.shortcut.isRegistered }) else { return }
        guard dictationShiftMismatch else { return }
        registerDictationTriggers()
    }

    /// Whether a push-to-talk listener wants Shift and doesn't have it, or the other way round.
    private var dictationShiftMismatch: Bool {
        pushToTalkShortcuts.contains { entry in
            guard case .keyboard(let shortcut) = entry.trigger else { return false }
            return wantsShiftShortcut(for: shortcut) != entry.shortcut.wantsShift
        }
    }


    private func applyMeetingSettings() {
        if !settings.stopAfterCall { meetings.capturing?.callEnd = nil }
        if startsServices { meetingDetector.isEnabled = settings.detectMeetings }
        meetingDetector.timeout = settings.meetingPromptTimeout.seconds
        meetings.notesSettings = settings
        meetings.remembersVoices = settings.rememberVoices
    }

    func saveSettings() {
        reportTelemetrySettings()
        if !settings.sendsAfterPaste { holdBackReturn() }
        if startsServices { applyDockVisibility() }
        syncShiftShortcut()
        do {
            let registered = SMAppService.mainApp.status == .enabled
            if settings.launchAtLogin != registered {
                if settings.launchAtLogin { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            }
            try persist()
            if !settings.saveHistory { deleteKeptAudio() }
        } catch {
            settings.launchAtLogin = SMAppService.mainApp.status == .enabled
            statusMessage = L10n.tr("Could not save settings: %@", String(error.localizedDescription))
        }
        applyAppearance()
        applyMeetingSettings()
        onPresentationChange?()
    }

    /// Reports whitelisted setting keys as enum cases only, and applies the
    /// telemetry switch at once, so turning it off stops sends and clears the queue.
    private func reportTelemetrySettings() {
        // An unreadable workspace cannot save a choice, so the switch stays off
        // instead of showing on while nothing could be sent.
        if !storageIsReadable { settings.telemetryEnabled = false }
        telemetry.setEnabled(storageIsReadable && settings.telemetryEnabled)
        guard storageIsReadable else { return }
        guard let baseline = telemetryBaseline else {
            telemetryBaseline = settings
            return
        }
        guard baseline != settings else { return }
        let changes = pendingTelemetryChanges
        telemetryBaseline = settings
        for change in changes {
            telemetry.record(.settingChanged(change))
        }
    }

    /// The settings the next save would report. Empty while the workspace is
    /// unreadable or before a readable load set a baseline, so defaults never
    /// read as edits the person made.
    var pendingTelemetryChanges: [TelemetrySettingChange] {
        guard storageIsReadable, let baseline = telemetryBaseline else { return [] }
        return TelemetrySettingsDiff.changes(from: baseline, to: settings)
    }

    func applyDockVisibility() {
        let application = NSApplication.shared
        let policy: NSApplication.ActivationPolicy = settings.showInDock ? .regular : .accessory
        guard application.activationPolicy() != policy else { return }
        if !application.setActivationPolicy(policy) {
            settings.showInDock = application.activationPolicy() == .regular
            statusMessage = L10n.tr("Could not change Dock visibility. Try restarting BetterWispr.")
        }
    }

    private func applyAppearance() {
        NSApplication.shared.appearance = switch settings.theme {
        case .system: nil
        case .light, .cream: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    private func persist() throws {
        guard storageIsReadable else {
            throw NSError(domain: "BetterWispr", code: 1, userInfo: [NSLocalizedDescriptionKey:
                L10n.tr("The existing workspace could not be read, so it will not be overwritten. Back it up in %@ and restart.", String(store.directory.path))])
        }
        var state = SavedState()
        state.settings = settings
        state.history = history
        state.vocabulary = vocabulary
        try store.save(state)
        unsavedDictationIDs.removeAll()
    }

    func exportHistory() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "BetterWispr-history.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(history).write(to: url, options: .atomic)
            statusMessage = L10n.tr("History exported.")
        } catch { statusMessage = L10n.tr("Export failed: %@", String(error.localizedDescription)) }
    }

    func requestMicrophone() {
        Task {
            microphoneGranted = await AVCaptureDevice.requestAccess(for: .audio)
            if !microphoneGranted {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }
        }
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        accessibilityGranted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        guard !accessibilityGranted else { return }
        Self.openAccessibilitySettings()
    }

    /// macOS shows its Accessibility prompt only once and not while it still holds an earlier entry for the app, so open the pane the switch lives in. The older anchor is tried first because it is the one that answers on every macOS this app runs on, with the System Settings identifier as a fallback.
    private static func openAccessibilitySettings() {
        let legacy = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        let settings = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        guard let legacyURL = URL(string: legacy), let settingsURL = URL(string: settings) else { return }
        if !NSWorkspace.shared.open(legacyURL) { NSWorkspace.shared.open(settingsURL) }
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Turning the integration on asks for Calendar access; a denial turns it back off and opens Privacy settings.
    func useCalendar(_ isOn: Bool) {
        settings.useCalendar = isOn
        saveSettings()
        guard isOn else { return }
        Task {
            calendarGranted = await calendarEvents.requestAccess()
            guard calendarGranted else {
                settings.useCalendar = false
                saveSettings()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                return
            }
            calendarAccounts = await calendarEvents.accounts()
        }
    }

    /// Opens Internet Accounts in System Settings, where Google, Outlook, Exchange, Yahoo and iCloud calendars are added to this Mac.
    func addCalendarAccount() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
    }

    /// Re-reads the events in `interval` from the calendars meeting notes use, for the Calendar page.
    func refreshCalendarEvents(in interval: DateInterval) async {
        calendarGranted = CalendarEvents.isAuthorized
        guard settings.useCalendar, calendarGranted else { shownCalendarEvents = []; return }
        let accounts = await calendarEvents.accounts()
        let events = await calendarEvents.events(excluding: settings.excludedCalendarIDs, in: interval)
        guard !Task.isCancelled else { return }
        calendarAccounts = accounts
        shownCalendarEvents = events
    }

    func refreshPermissions() {
        refreshCalendars()
        microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let previouslyGranted = accessibilityGranted
        let previousFunctionKeyAction = functionKeySystemAction
        let previouslyMonitoring = inputMonitoringGranted
        accessibilityGranted = AXIsProcessTrusted()
        functionKeySystemAction = FunctionKeySystemAction.current()
        inputMonitoringGranted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        if previouslyGranted != accessibilityGranted || previousFunctionKeyAction != functionKeySystemAction || previouslyMonitoring != inputMonitoringGranted, !isBusy { registerShortcut() }
    }

    /// Asks macOS for Input Monitoring, which hearing the function key and other keyboard events needs. The system
    /// prompt points at System Settings > Privacy & Security > Input Monitoring, where the toggle lives.
    func requestInputMonitoring() {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        inputMonitoringGranted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    private func refreshCalendars() {
        calendarGranted = CalendarEvents.isAuthorized
        guard settings.useCalendar, calendarGranted else { calendarAccounts = []; return }
        Task { calendarAccounts = await calendarEvents.accounts() }
    }

    func selectMicrophone(_ choice: AudioInputDevice?) {
        settings.microphone = choice
        recorder.microphone = choice
        saveSettings()
        meetings.useMicrophone(choice)
    }

    func selectNotesModel(_ selection: NotesModelSelection) {
        guard meetings.runs.isEmpty else { return }
        settings.notesSelection = selection
        saveNotesSettings()
        if case .cli(let cli) = selection { Task { await refreshNotesCLIModels(cli) } }
    }

    func selectNotesModel(_ selection: NotesModelSelection?, for choice: WritableKeyPath<AppSettings, NotesModelSelection?>) {
        settings[keyPath: choice] = selection
        saveNotesSettings()
        if case .cli(let cli) = selection { Task { await refreshNotesCLIModels(cli) } }
    }

    func refreshNotesCLIModels(_ cli: NotesCLI) async {
        guard loadingNotesCatalogs.insert(cli).inserted else { return }
        defer { loadingNotesCatalogs.remove(cli) }
        notesCatalogErrors[cli] = nil
        do {
            let catalog = try await NotesCLICatalog.load(cli)
            try Task.checkCancellation()
            notesCLICatalogs[cli] = catalog
            if settings.cliModel(cli).isEmpty, let defaultID = catalog.defaultID, meetings.runs.isEmpty {
                settings.setCLIModel(defaultID, for: cli)
                saveNotesSettings()
            }
        } catch {
            if !Task.isCancelled { notesCatalogErrors[cli] = error.localizedDescription }
        }
    }

    func saveNotesSettings() {
        meetings.notesSettings = settings
        saveSettings()
    }

    private func refreshMicrophones() {
        microphones = AudioInputs.available()
        automaticMicrophone = AudioInputs.systemDefault()
    }

    func dismissCard() {
        guard !isBusy else { return }
        if phase.isAsking { answerQuestion(false); return }
        if phase == .sending { holdBackReturn(); return }
        cancelledRecording = nil
        failedRecording = nil
        failedTranslation = nil
        phase = .idle
    }

    func noSpeechHeard() {
        // An earlier dictation waiting for this one to send it must still report that it wasn't sent.
        guard !settings.showNoSpeechNotice, continuesIn == nil else { fail(.noSpeech); return }
        statusMessage = ""
        phase = .idle
    }

    private func abandon(_ failure: DictationFailure) {
        discardRecording()
        fail(failure)
    }

    private func fail(_ failure: DictationFailure) {
        var failure = failure
        if continuesIn != nil {
            // This dictation took over the send from the one before, which stays pasted.
            failure.message += L10n.tr(" Your earlier dictation was pasted but not sent.")
            continuesIn = nil
        }
        Logger(subsystem: "org.betterwispr.app", category: "Dictation").error("Dictation failed: \(failure.title, privacy: .public) \(failure.message, privacy: .public)")
        statusMessage = failure.message
        present(.failed(failure), for: 6)
        playFeedback(.attention)
    }

    func playFeedback(_ cue: DictationSound) {
        feedbackSound?.stop()
        guard settings.soundEffects, meetings.capturingID == nil, let sound = cue.sound(named: settings.soundName(for: cue)) else { return }
        sound.volume = settings.soundVolume
        sound.play()
        feedbackSound = sound
    }

    /// Shows a capsule card that closes itself unless another phase replaced it first.
    private func present(_ card: RecordingPhase, for seconds: Double) {
        phase = card
        cardDuration = seconds
        cardDeadline = Date().addingTimeInterval(seconds)
        let dismissal = ContinuousClock.now.advanced(by: .seconds(seconds))
        cardDismissal = Task { [weak self] in
            try? await Task.sleep(until: dismissal, tolerance: .zero, clock: .continuous)
            guard !Task.isCancelled, let self, self.phase == card else { return }
            self.dismissCard()
        }
    }
}
