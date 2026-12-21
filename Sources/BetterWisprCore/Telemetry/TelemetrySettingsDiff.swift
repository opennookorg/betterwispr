import Foundation

/// The settings whose changes are reported. Values are enum cases, booleans or
/// language codes only; nothing the user typed is in this list.
public enum TelemetrySettingKey: String, CaseIterable, Sendable {
    case theme
    case dictationMode = "dictation_mode"
    case cleanup
    case language
    case historyRetention = "history_retention"
    case capsulePosition = "capsule_position"
    case autoPaste = "auto_paste"
    case copyToClipboard = "copy_to_clipboard"
    case saveHistory = "save_history"
    case writesNumbersAsDigits = "writes_numbers_as_digits"
    case appendTrailingSpace = "append_trailing_space"
    case showCapsule = "show_capsule"
    case hideCapsuleWhileDictating = "hide_capsule_while_dictating"
    case showLiveText = "show_live_text"
    case showNoSpeechNotice = "show_no_speech_notice"
    case soundEffects = "sound_effects"
    case pauseMediaWhileDictating = "pause_media_while_dictating"
    case muteOtherAppsWhileDictating = "mute_other_apps_while_dictating"
    case detectMeetings = "detect_meetings"
    case useCalendar = "use_calendar"
    case mcpServer = "mcp_server"
    case launchAtLogin = "launch_at_login"
    case showInDock = "show_in_dock"
    case learnCorrections = "learn_corrections"
    case usePhraseBooster = "use_phrase_booster"
    case replaceLearnedWords = "replace_learned_words"
    case notifyLearnedCorrections = "notify_learned_corrections"
    case useScreenContext = "use_screen_context"
    case recognizeScreenText = "recognize_screen_text"
    case separateRoomVoices = "separate_room_voices"
    case rememberVoices = "remember_voices"
    case voiceTranslationCommands = "voice_translation_commands"
    case useMicrophoneKey = "use_microphone_key"
    case preferredTranslationLanguage = "preferred_translation_language"
}

public struct TelemetrySettingChange: Equatable, Sendable {
    public let key: TelemetrySettingKey
    public let value: String

    public init(_ key: TelemetrySettingKey, value: String) {
        self.key = key
        self.value = value
    }
}

/// Compares two settings snapshots and reports only the whitelisted keys. The
/// telemetry switch itself is never reported.
public enum TelemetrySettingsDiff {
    public static func changes(from previous: AppSettings, to current: AppSettings) -> [TelemetrySettingChange] {
        TelemetrySettingKey.allCases.compactMap { key in
            let before = value(of: key, in: previous)
            let after = value(of: key, in: current)
            return before == after ? nil : TelemetrySettingChange(key, value: after)
        }
    }

    static func value(of key: TelemetrySettingKey, in settings: AppSettings) -> String {
        switch key {
        case .theme: settings.theme.rawValue
        case .dictationMode: settings.dictationMode.rawValue
        case .cleanup: settings.cleanup.rawValue
        case .language: settings.language
        case .historyRetention: settings.historyRetention.rawValue
        case .capsulePosition: settings.capsulePlacement.rawValue
        case .autoPaste: flag(settings.autoPaste)
        case .copyToClipboard: flag(settings.copyToClipboard)
        case .saveHistory: flag(settings.saveHistory)
        case .writesNumbersAsDigits: flag(settings.writesNumbersAsDigits)
        case .appendTrailingSpace: flag(settings.appendTrailingSpace)
        case .showCapsule: flag(settings.showCapsule)
        case .hideCapsuleWhileDictating: flag(settings.hideCapsuleWhileDictating)
        case .showLiveText: flag(settings.showLiveText)
        case .showNoSpeechNotice: flag(settings.showNoSpeechNotice)
        case .soundEffects: flag(settings.soundEffects)
        case .pauseMediaWhileDictating: flag(settings.pauseMediaWhileDictating)
        case .muteOtherAppsWhileDictating: flag(settings.muteOtherAppsWhileDictating)
        case .detectMeetings: flag(settings.detectMeetings)
        case .useCalendar: flag(settings.useCalendar)
        case .mcpServer: flag(settings.mcpServer)
        case .launchAtLogin: flag(settings.launchAtLogin)
        case .showInDock: flag(settings.showInDock)
        case .learnCorrections: flag(settings.learnCorrections)
        case .usePhraseBooster: flag(settings.usePhraseBooster)
        case .replaceLearnedWords: flag(settings.replaceLearnedWords)
        case .notifyLearnedCorrections: flag(settings.notifyLearnedCorrections)
        case .useScreenContext: flag(settings.useScreenContext)
        case .recognizeScreenText: flag(settings.recognizeScreenText)
        case .separateRoomVoices: flag(settings.separateRoomVoices)
        case .rememberVoices: flag(settings.rememberVoices)
        case .voiceTranslationCommands: flag(settings.voiceTranslationCommands)
        case .useMicrophoneKey: flag(settings.usesInternalMicrophoneKey)
        case .preferredTranslationLanguage: settings.preferredTranslationLanguage
        }
    }

    private static func flag(_ value: Bool) -> String { value ? "on" : "off" }
}
