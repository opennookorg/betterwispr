import Foundation

public enum DictationMode: String, Codable, CaseIterable, Sendable {
    case hold, holdOnly, toggle

    /// What letting go of the shortcut does after holding it `seconds`, while the microphone is `recording` or still starting.
    public func release(afterHolding seconds: TimeInterval, recording: Bool) -> ShortcutRelease {
        if seconds < 0.3 { return self == .holdOnly ? .abandon : .keepListening }
        return recording ? .finish : .abandon
    }
}

public enum ShortcutRelease: Sendable {
    case keepListening, finish, abandon
}

public enum AppTheme: String, Codable, CaseIterable, Sendable {
    case system, light, cream, dark
}

/// A moment in a dictation that can play a sound.
public enum DictationSound: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
    case started, finished, cancelled, attention

    public var defaultSoundName: String {
        switch self {
        case .started: "Tink"
        case .finished: "Purr"
        case .cancelled: "Bottle"
        case .attention: "Basso"
        }
    }
}

/// Minutes a loaded speech model may sit unused before the app releases it.
public enum ModelIdleUnload: Int, Codable, CaseIterable, Sendable {
    case never = 0, fiveMinutes = 5, fifteenMinutes = 15, oneHour = 60

    public var delay: Duration? { self == .never ? nil : .seconds(rawValue * 60) }
}

/// Minutes a single dictation may run before BetterWispr stops and transcribes it automatically.
public enum DictationDurationLimit: Int, Codable, CaseIterable, Sendable {
    case fifteenMinutes = 15, thirtyMinutes = 30, oneHour = 60, twoHours = 120

    public var duration: TimeInterval { TimeInterval(rawValue * 60) }
}

/// Where the meeting-detected prompt appears on the screen showing the call.
public enum MeetingPromptPosition: String, Codable, CaseIterable, Sendable {
    case top, bottom
}

/// Where the floating capsule rests: along the top or bottom of the screen, or centred on a side edge.
public enum CapsulePlacement: String, Codable, CaseIterable, Sendable {
    case bottomCenter, bottomLeft, bottomRight, leftEdge, rightEdge, topCenter, topLeft, topRight

    /// Whether the capsule stands upright on a side edge rather than lying along the top or bottom.
    public var restsOnSide: Bool { self == .leftEdge || self == .rightEdge }

    /// Whether the capsule hangs below the menu bar.
    public var restsAtTop: Bool {
        switch self {
        case .topCenter, .topLeft, .topRight: true
        case .bottomCenter, .bottomLeft, .bottomRight, .leftEdge, .rightEdge: false
        }
    }
}

/// Where `capsulePlacement` was saved before it was named for placement.
private enum LegacyCapsuleKey: String, CodingKey {
    case capsulePosition
}

/// Seconds the meeting-detected prompt waits for an answer before it closes for that call.
public enum MeetingPromptTimeout: Int, Codable, CaseIterable, Sendable {
    case never = 0, fifteenSeconds = 15, thirtySeconds = 30, sixtySeconds = 60

    public var seconds: TimeInterval? { self == .never ? nil : TimeInterval(rawValue) }
}

/// How long saved dictations are kept before BetterWispr deletes them.
public enum HistoryRetention: String, Codable, CaseIterable, Sendable {
    case forever, latest100, threeDays, twoWeeks, threeMonths

    /// The oldest date this retention keeps, or nil when it has no age limit.
    public func cutoff(now: Date = .now, calendar: Calendar = .current) -> Date? {
        switch self {
        case .forever, .latest100: nil
        case .threeDays: calendar.date(byAdding: DateComponents(day: -3), to: now)
        case .twoWeeks: calendar.date(byAdding: DateComponents(day: -14), to: now)
        case .threeMonths: calendar.date(byAdding: DateComponents(month: -3), to: now)
        }
    }

    /// The dictations to keep from `history` (newest first); age limits delete nothing while `clockIsTrusted` is false.
    public func kept(_ history: [Transcript], now: Date = .now, calendar: Calendar = .current, clockIsTrusted: Bool = true) -> [Transcript] {
        if self == .latest100 { return Array(history.prefix(100)) }
        guard clockIsTrusted, let cutoff = cutoff(now: now, calendar: calendar) else { return history }
        return history.filter { $0.createdAt >= cutoff }
    }
}

/// Remembers when retention last read the clock, so a date set far ahead can't delete saved dictations.
public struct RetentionClock: Codable, Equatable, Sendable {
    public var lastSeen: Date?
    public var jumpSeen: Date?

    public init() {}

    /// Records `now` and says whether age limits may use it: a jump of over a day stays untrusted until it has held for a day.
    public mutating func observe(_ now: Date, newestDictation: Date?) -> Bool {
        let window: TimeInterval = 86_400
        if let last = lastSeen ?? newestDictation, now.timeIntervalSince(last) > window {
            guard let jump = jumpSeen, jump <= now else { jumpSeen = now; return false }
            guard now.timeIntervalSince(jump) >= window else { return false }
        }
        lastSeen = now
        jumpSeen = nil
        return true
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var selectedModelID: String = "apple"
    public var speechConnections: [SpeechConnection] = []
    public var notesConnections: [SpeechConnection] = []
    public var notesConnectionID: UUID?
    public var notesCLI: NotesCLI?
    public var claudeNotesModel: String = ""
    public var codexNotesModel: String = ""
    /// Lets Claude Code write meeting notes with any sign-in, such as an API key or a gateway; Ask, cleanup and review always need a Claude subscription.
    public var claudeCodeAnySignIn: Bool = false
    /// The Claude Code destination the user confirmed; meeting notes stop and ask again when it no longer matches.
    public var claudeCodeConfirmedDestination: String?
    public var language: String = "auto"
    /// Nil keeps Chinese in the script the speech model wrote.
    public var chineseScript: ChineseScript?
    /// Languages automatic detection chooses from with a Whisper model, or whose alphabet Parakeet keeps to; empty allows every language.
    public var dictationLanguages: Set<String> = []
    public var autoPaste: Bool = true
    /// Brings back the app and window where dictation started when focus moved elsewhere before pasting.
    public var returnToStartingWindow: Bool = true
    /// Presses Return after pasting into a recognized Claude prompt; see `ClaudePrompt`.
    public var sendToClaude: Bool = false
    /// Apps the user chose a keystroke for, posted after pasting whatever the focused field is; see `SendAfterPaste`.
    public var sendRules: [AppSendRule] = []
    /// Milliseconds before the send keystroke, during which another dictation can add more; nil uses `ClaudePrompt.defaultDelay`.
    public var sendDelayMilliseconds: Int?
    public var copyToClipboard: Bool = false
    public var saveHistory: Bool = true
    public var historyRetention: HistoryRetention = .forever
    public var historyClock = RetentionClock()
    /// Adds a space after pasted text so the next dictation doesn't run into it.
    public var appendTrailingSpace: Bool = false
    /// Writes spoken numbers as digits, such as "forty-two" as "42", in every language.
    public var writesNumbersAsDigits: Bool = true
    public var removeFinalPeriod: Bool = false
    public var showCapsule: Bool = true
    public var capsulePlacement: CapsulePlacement = .bottomCenter
    /// Shows Parakeet's provisional words in the capsule while recording.
    public var showLiveText: Bool = true
    public var hideCapsuleWhileDictating: Bool = false
    /// When off, a dictation with no words ends without the "No speech heard." card and its sound.
    public var showNoSpeechNotice: Bool = true
    public var soundEffects: Bool = true
    public static let soundVolumeRange: ClosedRange<Float> = 0.05...1
    public var soundVolume: Float = 0.6
    /// macOS system sound names picked per cue; missing cues use `DictationSound.defaultSoundName`.
    public var sounds: [DictationSound: String] = [:]
    /// Lowers other apps' audio while dictating instead of pausing or muting, then restores it. A workspace saved
    /// before it existed decodes it off, so an upgrade keeps the pausing and muting the user chose.
    public var musicModeWhileDictating: Bool = true
    public static let musicModeVolumeRange: ClosedRange<Float> = 0.05...0.75
    /// How loud other apps' audio stays while Music mode is active: a gain on the tapped audio, or before macOS 14.2 the factor applied to Music's and Spotify's own volume.
    public var musicModeVolumeLevel: Float = 0.30
    /// Pauses Music and Spotify while the microphone is open, then resumes only what it paused.
    public var pauseMediaWhileDictating: Bool = true
    /// Silences other apps while a dictation records, unless a known call app or a browser is using the microphone.
    public var muteOtherAppsWhileDictating: Bool = true
    public static let mediaDefaultsVersion = 1
    /// Workspaces saved before version 1 had pausing and muting off by default, so loading them turns both on once.
    public var mediaDefaultsVersion: Int = AppSettings.mediaDefaultsVersion
    /// Offers the notetaker when a known call app or web meeting starts recording.
    public var detectMeetings: Bool = true
    public var stopAfterCall: Bool = true
    public var meetingPromptPosition: MeetingPromptPosition = .bottom
    public var meetingPromptTimeout: MeetingPromptTimeout = .thirtySeconds
    /// Names a meeting note after the Calendar event under way when recording starts and lists its invitees.
    public var useCalendar: Bool = false
    /// Calendars, by EventKit calendar identifier, that meeting notes ignore.
    public var excludedCalendarIDs: Set<String> = []
    /// Lets AI apps read saved meetings through `BetterWispr --mcp`.
    public var mcpServer: Bool = false
    public var theme: AppTheme = .dark
    public var launchAtLogin: Bool = false
    public var showInDock: Bool = false
    public var silenceThreshold: Float = 0.002
    public var unloadModelWhenIdle: ModelIdleUnload = .never
    /// Maximum length of a single dictation before it stops automatically so a forgotten toggle cannot run overnight.
    public var maximumRecordingDuration: DictationDurationLimit = .thirtyMinutes
    /// Triggers that dictate while held and finish when released. Hold the trigger to speak; let go to finish.
    public var pushToTalkTriggers: [DictationTrigger] = [.keyboard(.optionSpace)]
    /// Triggers that start hands-free dictation with a press and finish it with the next press. The fixed double-tap
    /// function-key trigger is always on and is not stored here.
    public var handsFreeTriggers: [DictationTrigger] = []
    /// The shortcut a workspace saved in the old Hold or tap mode dictated with: a quick tap keeps listening hands-free
    /// instead of finishing. Only the upgrade writes it, so the behaviour can't be chosen as a new trigger.
    public var tapToHandsFreeShortcut: DictationShortcut?
    /// The single dictation shortcut workspaces saved before triggers had, kept in sync so older app versions can
    /// still read a workspace this version saves. The app itself starts dictation through the trigger lists.
    public var shortcut: DictationShortcut = .optionSpace
    /// The dictation mode saved the same way; see `shortcut`.
    public var dictationMode: DictationMode = .hold
    /// Whether the firmware microphone key is currently remapped to the dictation shortcut by a keyboard rule.
    public var usesInternalMicrophoneKey = false
    /// Optional extra shortcut that cancels a dictation without pasting it; Escape always cancels.
    public var cancelShortcut: DictationShortcut?
    public var selectedTextShortcut: DictationShortcut?
    /// Shortcut that dictates and writes the text in the shape of the app it lands in.
    public var formatShortcut: DictationShortcut = .fnControl
    public var learnCorrections: Bool = true
    /// Lets the Parakeet phrase booster rescore English dictation with vocabulary and screen names.
    public var usePhraseBooster: Bool = true
    /// When off, learned entries only guide the speech model and never rewrite the transcript afterwards.
    public var replaceLearnedWords: Bool = true
    /// Shows a toast with Undo when a correction is learned; learning happens either way.
    public var notifyLearnedCorrections: Bool = true
    public var cleanup: CleanupLevel = .light
    /// Sends selected text, clipboard text and the focused window's text to the cleanup provider during Medium cleanup.
    public var useScreenContext: Bool = false
    /// Reads window text from pixels when the app exposes too little through Accessibility; needs Screen Recording.
    public var recognizeScreenText: Bool = false
    /// Missing contexts use `.formal`, which leaves the transcript as recognized.
    public var styles: [StyleContext: StyleTone] = [:]
    /// Checked in order; see `[WritingMode].match`.
    public var modes: [WritingMode] = []
    /// Nil uses Automatic: the macOS default input, or the built-in mic instead of a Bluetooth headset while the lid is open.
    public var microphone: AudioInputDevice?
    /// The user closed the meeting card that offers the speaker detection download.
    public var dismissedSpeakerDetectionOffer: Bool = false
    /// Speaker detection also tells apart people in the room who share the user's microphone.
    public var separateRoomVoices: Bool = false
    /// Speaker detection keeps the voices the user names on this Mac and names them again in later meetings.
    public var rememberVoices: Bool = false
    public var notesModel: String?
    /// Nil writes meeting notes in the meeting's spoken language.
    public var summaryLanguage: String?
    /// Nil asks questions with the notes model.
    public var askSelection: NotesModelSelection?
    public var cleanupSelection: NotesModelSelection?
    public var translationSelection: NotesModelSelection?
    public var preferredTranslationLanguage = "en"
    public var voiceTranslationCommands = false
    public var notesBuiltIn: Bool = false
    /// The newest onboarding the user finished or skipped; 0 shows it again.
    public var completedOnboardingVersion: Int = 0
    /// The onboarding page to resume after quitting midway.
    public var onboardingStep: Int = 0
    /// Anonymous usage counts, on by default; off stops every send and clears the queue.
    public var telemetryEnabled: Bool = true

    public var notesSelection: NotesModelSelection {
        get {
            if let notesCLI { return .cli(notesCLI) }
            if let notesConnectionID { return .connection(notesConnectionID) }
            return notesModel.map(NotesModelSelection.ollama) ?? (notesBuiltIn ? .builtIn : .apple)
        }
        set {
            notesConnectionID = nil
            notesModel = nil
            notesCLI = nil
            notesBuiltIn = false
            switch newValue {
            case .apple: break
            case .builtIn: notesBuiltIn = true
            case .ollama(let name): notesModel = name
            case .connection(let id): notesConnectionID = id
            case .cli(let cli): notesCLI = cli
            }
        }
    }

    /// The keyboard shortcut that carries modifier-key behaviour such as the Esc cancel chord: the first configured
    /// keyboard trigger, push to talk first.
    public var primaryShortcut: DictationShortcut {
        let keyboards = dictationKeyboardShortcuts
        return keyboards.first ?? .optionSpace
    }

    /// The trigger hints name, so they never point at a shortcut nothing listens for. A keyboard shortcut is named
    /// before a mouse button, which has no name on screen; the fixed double-tap of the function key is always there.
    private var primaryTrigger: DictationTrigger? {
        dictationKeyboardShortcuts.first.map(DictationTrigger.keyboard) ?? pushToTalkTriggers.first ?? handsFreeTriggers.first
    }

    public var primaryTriggerName: String { primaryTrigger?.displayName ?? L10n.tr("Double-tap fn") }

    /// The primary trigger for VoiceOver, with the same fallback as `primaryTriggerName`.
    public var primaryTriggerSpokenName: String { primaryTrigger?.spokenName ?? L10n.tr("Double-tap the function key") }

    /// Whether hints should say Hold instead of Press for the primary trigger. Only a keyboard shortcut can be held,
    /// so a mouse button only answers this when nothing else dictates.
    public var primaryShortcutIsHeld: Bool {
        let held = pushToTalkTriggers.compactMap { trigger -> DictationShortcut? in
            if case .keyboard(let shortcut) = trigger { return shortcut }
            return nil
        }
        let keyboards = dictationKeyboardShortcuts
        guard let first = keyboards.first else { return !pushToTalkTriggers.isEmpty }
        return held.contains { $0.overlaps(first) }
    }

    /// Whether an F5 rule is a dictation trigger, which the microphone key stands in for. A toggle workspace that
    /// upgrades to F5 hands-free keeps the capability it had, so both lists count.
    public var hasMicrophoneKeyTrigger: Bool { dictationTriggers.contains { $0 == .keyboard(.f5) } }

    /// Every trigger that can start a dictation, in the order the dialog lists them.
    public var dictationTriggers: [DictationTrigger] { pushToTalkTriggers + handsFreeTriggers }

    /// Whether letting go of this trigger quickly keeps listening hands-free, which the Hold or tap upgrade preserves.
    public func tapsToHandsFree(_ trigger: DictationTrigger) -> Bool {
        guard let legacy = tapToHandsFreeShortcut, case .keyboard(let shortcut) = trigger else { return false }
        return shortcut.overlaps(legacy)
    }

    /// Every keyboard shortcut configured for dictation, push to talk first.
    public var dictationKeyboardShortcuts: [DictationShortcut] {
        (pushToTalkTriggers + handsFreeTriggers).compactMap {
            if case .keyboard(let shortcut) = $0 { return shortcut }
            return nil
        }
    }

    /// Refreshes the legacy single-shortcut fields from the trigger lists, so older app versions still read this
    /// workspace: a hands-free-only setup reads as toggle, everything else as hold.
    public mutating func syncLegacyShortcut() {
        shortcut = primaryShortcut
        dictationMode = pushToTalkTriggers.isEmpty && !handsFreeTriggers.isEmpty ? .toggle : .hold
    }

    public var askSettings: AppSettings {
        var settings = self
        if let askSelection { settings.notesSelection = askSelection }
        return settings
    }

    public var cleanupSettings: AppSettings {
        var settings = self
        if let cleanupSelection { settings.notesSelection = cleanupSelection }
        return settings
    }

    public mutating func deselectNotesConnection(_ id: UUID) {
        if notesConnectionID == id { notesSelection = .apple }
        if askSelection == .connection(id) { askSelection = nil }
        if cleanupSelection == .connection(id) { cleanupSelection = nil }
        if translationSelection == .connection(id) { translationSelection = nil }
    }

    public init() {}

    /// The vocabulary entries that may rewrite a transcript after recognition.
    public func replacements(_ vocabulary: [VocabularyEntry]) -> [VocabularyEntry] {
        replaceLearnedWords ? vocabulary : vocabulary.filter { !$0.learned }
    }

    public func tone(for context: StyleContext) -> StyleTone { styles[context] ?? .formal }

    /// Whether any app gets a keystroke after pasting, through Send to Claude or a rule the user wrote.
    public var sendsAfterPaste: Bool { sendToClaude || sendRules.contains(where: \.isEnabled) }

    public var sendDelay: Duration { .milliseconds(min(max(sendDelayMilliseconds ?? ClaudePrompt.defaultDelay, 0), 5_000)) }
    public func soundName(for cue: DictationSound) -> String { sounds[cue] ?? cue.defaultSoundName }

    public func cliModel(_ cli: NotesCLI) -> String { cli == .claudeCode ? claudeNotesModel : codexNotesModel }

    public mutating func setCLIModel(_ model: String, for cli: NotesCLI) {
        if cli == .claudeCode { claudeNotesModel = model } else { codexNotesModel = model }
    }

    public func allowsAnySignIn(_ cli: NotesCLI) -> Bool { cli == .claudeCode && claudeCodeAnySignIn }

    public var notesModelName: String {
        switch notesSelection {
        case .apple: "Apple Intelligence"
        case .builtIn: "Built-in · \(BuiltInModel.displayName)"
        case .ollama(let name): "Ollama · \(name)"
        case .connection(let id): notesConnections.first { $0.id == id }.map { "\($0.name) · \($0.modelID)" } ?? "Missing notes connection"
        case .cli(let cli): "\(cli.name) · \(cliModel(cli).isEmpty ? "Choose a model" : cliModel(cli))"
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        selectedModelID = try container.decode(String.self, forKey: .selectedModelID)
        speechConnections = try container.decodeIfPresent([SpeechConnection].self, forKey: .speechConnections) ?? []
        notesConnections = try container.decodeIfPresent([SpeechConnection].self, forKey: .notesConnections) ?? []
        notesConnectionID = try container.decodeIfPresent(UUID.self, forKey: .notesConnectionID)
        notesCLI = try container.decodeIfPresent(NotesCLI.self, forKey: .notesCLI)
        claudeNotesModel = try container.decodeIfPresent(String.self, forKey: .claudeNotesModel) ?? ""
        codexNotesModel = try container.decodeIfPresent(String.self, forKey: .codexNotesModel) ?? ""
        claudeCodeAnySignIn = try container.decodeIfPresent(Bool.self, forKey: .claudeCodeAnySignIn) ?? false
        claudeCodeConfirmedDestination = try? container.decodeIfPresent(String.self, forKey: .claudeCodeConfirmedDestination)
        language = try container.decode(String.self, forKey: .language)
        chineseScript = try container.decodeIfPresent(ChineseScript.self, forKey: .chineseScript)
        dictationLanguages = try container.decodeIfPresent(Set<String>.self, forKey: .dictationLanguages) ?? []
        autoPaste = try container.decode(Bool.self, forKey: .autoPaste)
        returnToStartingWindow = try container.decodeIfPresent(Bool.self, forKey: .returnToStartingWindow) ?? true
        sendToClaude = try container.decodeIfPresent(Bool.self, forKey: .sendToClaude) ?? false
        sendRules = try container.decodeIfPresent([AppSendRule].self, forKey: .sendRules) ?? []
        sendDelayMilliseconds = try container.decodeIfPresent(Int.self, forKey: .sendDelayMilliseconds)
        copyToClipboard = try container.decodeIfPresent(Bool.self, forKey: .copyToClipboard) ?? false
        saveHistory = try container.decode(Bool.self, forKey: .saveHistory)
        historyRetention = try container.decodeIfPresent(HistoryRetention.self, forKey: .historyRetention) ?? .forever
        historyClock = try container.decodeIfPresent(RetentionClock.self, forKey: .historyClock) ?? RetentionClock()
        appendTrailingSpace = try container.decodeIfPresent(Bool.self, forKey: .appendTrailingSpace) ?? false
        writesNumbersAsDigits = try container.decodeIfPresent(Bool.self, forKey: .writesNumbersAsDigits) ?? true
        removeFinalPeriod = try container.decodeIfPresent(Bool.self, forKey: .removeFinalPeriod) ?? false
        showCapsule = try container.decode(Bool.self, forKey: .showCapsule)
        let legacy = try decoder.container(keyedBy: LegacyCapsuleKey.self)
        capsulePlacement = (try? container.decodeIfPresent(CapsulePlacement.self, forKey: .capsulePlacement))
            ?? (try? legacy.decodeIfPresent(CapsulePlacement.self, forKey: .capsulePosition))
            ?? .bottomCenter
        showLiveText = try container.decodeIfPresent(Bool.self, forKey: .showLiveText) ?? true
        hideCapsuleWhileDictating = try container.decodeIfPresent(Bool.self, forKey: .hideCapsuleWhileDictating) ?? false
        showNoSpeechNotice = try container.decodeIfPresent(Bool.self, forKey: .showNoSpeechNotice) ?? true
        soundEffects = try container.decodeIfPresent(Bool.self, forKey: .soundEffects) ?? true
        soundVolume = min(max(try container.decodeIfPresent(Float.self, forKey: .soundVolume) ?? 0.6, Self.soundVolumeRange.lowerBound), Self.soundVolumeRange.upperBound)
        sounds = try container.decodeIfPresent([DictationSound: String].self, forKey: .sounds) ?? [:]
        musicModeWhileDictating = try container.decodeIfPresent(Bool.self, forKey: .musicModeWhileDictating) ?? false
        musicModeVolumeLevel = min(max(try container.decodeIfPresent(Float.self, forKey: .musicModeVolumeLevel) ?? 0.30, Self.musicModeVolumeRange.lowerBound), Self.musicModeVolumeRange.upperBound)
        pauseMediaWhileDictating = try container.decodeIfPresent(Bool.self, forKey: .pauseMediaWhileDictating) ?? true
        muteOtherAppsWhileDictating = try container.decodeIfPresent(Bool.self, forKey: .muteOtherAppsWhileDictating) ?? true
        mediaDefaultsVersion = try container.decodeIfPresent(Int.self, forKey: .mediaDefaultsVersion) ?? 0
        if mediaDefaultsVersion < Self.mediaDefaultsVersion {
            pauseMediaWhileDictating = true
            muteOtherAppsWhileDictating = true
            mediaDefaultsVersion = Self.mediaDefaultsVersion
        }
        stopAfterCall = try container.decodeIfPresent(Bool.self, forKey: .stopAfterCall) ?? true
        detectMeetings = try container.decodeIfPresent(Bool.self, forKey: .detectMeetings) ?? true
        meetingPromptPosition = (try? container.decodeIfPresent(MeetingPromptPosition.self, forKey: .meetingPromptPosition)) ?? .bottom
        meetingPromptTimeout = (try? container.decodeIfPresent(MeetingPromptTimeout.self, forKey: .meetingPromptTimeout)) ?? .thirtySeconds
        useCalendar = try container.decodeIfPresent(Bool.self, forKey: .useCalendar) ?? false
        excludedCalendarIDs = try container.decodeIfPresent(Set<String>.self, forKey: .excludedCalendarIDs) ?? []
        mcpServer = try container.decodeIfPresent(Bool.self, forKey: .mcpServer) ?? false
        theme = try container.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .dark
        launchAtLogin = try container.decode(Bool.self, forKey: .launchAtLogin)
        showInDock = try container.decodeIfPresent(Bool.self, forKey: .showInDock) ?? false
        silenceThreshold = try container.decode(Float.self, forKey: .silenceThreshold)
        unloadModelWhenIdle = try container.decodeIfPresent(ModelIdleUnload.self, forKey: .unloadModelWhenIdle) ?? .never
        maximumRecordingDuration = (try? container.decodeIfPresent(DictationDurationLimit.self, forKey: .maximumRecordingDuration)) ?? .thirtyMinutes
        dictationMode = (try? container.decodeIfPresent(DictationMode.self, forKey: .dictationMode)) ?? .hold
        shortcut = try container.decodeIfPresent(DictationShortcut.self, forKey: .shortcut) ?? .optionSpace
        // Workspaces saved before dictation triggers kept one shortcut and a dictation mode: a toggle shortcut becomes
        // hands-free, everything else becomes push to talk. A toggle on fn alone becomes push to talk, because the
        // fixed double-tap already owns fn in hands-free and a hands-free fn trigger would never fire.
        tapToHandsFreeShortcut = try container.decodeIfPresent(DictationShortcut.self, forKey: .tapToHandsFreeShortcut)
        if let pushToTalk = try container.decodeIfPresent([DictationTrigger].self, forKey: .pushToTalkTriggers) {
            pushToTalkTriggers = pushToTalk
        } else if dictationMode == .toggle, !DictationTrigger.keyboard(shortcut).isFunctionTap {
            pushToTalkTriggers = []
            handsFreeTriggers = [.keyboard(shortcut)]
        } else {
            pushToTalkTriggers = [.keyboard(shortcut)]
            // Hold or tap, and the mode a workspace saved before there was one, kept listening hands-free on a quick
            // tap. fn is left out, since its presses go through the double-tap tracker instead.
            if dictationMode != .holdOnly, !DictationTrigger.keyboard(shortcut).isFunctionTap, tapToHandsFreeShortcut == nil {
                tapToHandsFreeShortcut = shortcut
            }
        }
        handsFreeTriggers = try container.decodeIfPresent([DictationTrigger].self, forKey: .handsFreeTriggers) ?? handsFreeTriggers
        usesInternalMicrophoneKey = try container.decodeIfPresent(Bool.self, forKey: .usesInternalMicrophoneKey) ?? false
        cancelShortcut = try container.decodeIfPresent(DictationShortcut.self, forKey: .cancelShortcut)
        selectedTextShortcut = try container.decodeIfPresent(DictationShortcut.self, forKey: .selectedTextShortcut)
        formatShortcut = try container.decodeIfPresent(DictationShortcut.self, forKey: .formatShortcut) ?? .fnControl
        microphone = try container.decodeIfPresent(AudioInputDevice.self, forKey: .microphone)
        dismissedSpeakerDetectionOffer = try container.decodeIfPresent(Bool.self, forKey: .dismissedSpeakerDetectionOffer) ?? false
        separateRoomVoices = try container.decodeIfPresent(Bool.self, forKey: .separateRoomVoices) ?? false
        rememberVoices = try container.decodeIfPresent(Bool.self, forKey: .rememberVoices) ?? false
        learnCorrections = try container.decodeIfPresent(Bool.self, forKey: .learnCorrections) ?? true
        usePhraseBooster = try container.decodeIfPresent(Bool.self, forKey: .usePhraseBooster) ?? true
        replaceLearnedWords = try container.decodeIfPresent(Bool.self, forKey: .replaceLearnedWords) ?? true
        notifyLearnedCorrections = try container.decodeIfPresent(Bool.self, forKey: .notifyLearnedCorrections) ?? true
        cleanup = try container.decodeIfPresent(CleanupLevel.self, forKey: .cleanup) ?? .light
        useScreenContext = try container.decodeIfPresent(Bool.self, forKey: .useScreenContext) ?? false
        recognizeScreenText = try container.decodeIfPresent(Bool.self, forKey: .recognizeScreenText) ?? false
        styles = try container.decodeIfPresent([StyleContext: StyleTone].self, forKey: .styles) ?? [:]
        modes = try container.decodeIfPresent([WritingMode].self, forKey: .modes) ?? []
        notesModel = try container.decodeIfPresent(String.self, forKey: .notesModel)
        summaryLanguage = try? container.decodeIfPresent(String.self, forKey: .summaryLanguage)
        askSelection = try? container.decodeIfPresent(NotesModelSelection.self, forKey: .askSelection)
        cleanupSelection = try? container.decodeIfPresent(NotesModelSelection.self, forKey: .cleanupSelection)
        translationSelection = try? container.decodeIfPresent(NotesModelSelection.self, forKey: .translationSelection)
        if let language = try? container.decodeIfPresent(String.self, forKey: .preferredTranslationLanguage),
           DictationTranslator.targetLanguages.contains(language) {
            preferredTranslationLanguage = language
        }
        voiceTranslationCommands = (try? container.decodeIfPresent(Bool.self, forKey: .voiceTranslationCommands)) ?? false
        notesBuiltIn = try container.decodeIfPresent(Bool.self, forKey: .notesBuiltIn) ?? false
        completedOnboardingVersion = try container.decodeIfPresent(Int.self, forKey: .completedOnboardingVersion) ?? 0
        onboardingStep = try container.decodeIfPresent(Int.self, forKey: .onboardingStep) ?? 0
        telemetryEnabled = try container.decodeIfPresent(Bool.self, forKey: .telemetryEnabled) ?? true
    }
}
