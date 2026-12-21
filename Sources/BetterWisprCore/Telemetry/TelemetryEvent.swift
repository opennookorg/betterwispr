import Foundation

/// The usage events BetterWispr may send. Wire names are stable.
public enum TelemetryEventName: String, Codable, CaseIterable, Sendable {
    case appLaunched = "app_launched"
    case dictationCompleted = "dictation_completed"
    case transcriptionFailed = "transcription_failed"
    case modelInstalled = "model_installed"
    case modelUninstalled = "model_uninstalled"
    case meetingStarted = "meeting_notes_started"
    case meetingStopped = "meeting_notes_stopped"
    case settingChanged = "setting_changed"
    case onboardingStep = "onboarding_step_reached"
}

/// Every property an event may carry. This closed list is the redaction
/// boundary: a call site cannot attach text under a new key, so transcripts,
/// clipboard contents, file paths and prompts have nowhere to go.
public enum TelemetryProperty: String, Codable, CaseIterable, Sendable {
    case appVersion = "app_version"
    case macosVersion = "macos_version"
    case architecture = "architecture"
    case durationBucket = "duration_bucket"
    case wordCountBucket = "word_count_bucket"
    case engine = "engine"
    case modelID = "model_id"
    case formatting = "formatting"
    case errorCode = "error_code"
    case setting = "setting"
    case settingValue = "setting_value"
    case step = "step"

    /// Properties whose value is a name from the app or a provider, so it is
    /// cleaned before it leaves the app.
    public var carriesIdentifier: Bool {
        switch self {
        case .modelID, .appVersion, .macosVersion, .architecture: true
        case .durationBucket, .wordCountBucket, .engine, .formatting, .errorCode, .setting, .settingValue, .step: false
        }
    }
}

public enum TelemetryValue: Codable, Equatable, Sendable {
    case string(String)
    case integer(Int)
    case bool(Bool)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}

/// One usage event with coarse properties. Build these through the factories
/// below; `properties` is not meant to be assembled at a call site.
public struct TelemetryEvent: Equatable, Sendable {
    public let name: TelemetryEventName
    public let properties: [TelemetryProperty: TelemetryValue]

    public init(name: TelemetryEventName, properties: [TelemetryProperty: TelemetryValue] = [:]) {
        self.name = name
        self.properties = properties
    }
}

extension TelemetryEvent: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, properties
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(TelemetryEventName.self, forKey: .name)
        let raw = try container.decode([String: TelemetryValue].self, forKey: .properties)
        properties = Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in
            TelemetryProperty(rawValue: key).map { ($0, value) }
        })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(Dictionary(uniqueKeysWithValues: properties.map { ($0.key.rawValue, $0.value) }), forKey: .properties)
    }
}

extension TelemetryEvent {
    public static func appLaunched(_ environment: TelemetryEnvironment) -> TelemetryEvent {
        TelemetryEvent(name: .appLaunched, properties: [
            .appVersion: .string(TelemetrySanitizer.identifier(environment.appVersion)),
            .macosVersion: .string(TelemetrySanitizer.identifier(environment.osVersion)),
            .architecture: .string(TelemetrySanitizer.identifier(environment.architecture)),
        ])
    }

    /// Coarse shape of a finished dictation; never its text.
    public static func dictationCompleted(duration: TimeInterval, wordCount: Int, engine: SpeechEngine, modelID: String, formatting: Bool) -> TelemetryEvent {
        TelemetryEvent(name: .dictationCompleted, properties: [
            .durationBucket: .string(TelemetryBuckets.duration(duration)),
            .wordCountBucket: .string(TelemetryBuckets.words(wordCount)),
            .engine: .string(engine.rawValue),
            .modelID: .string(modelIdentifier(modelID, engine: engine)),
            .formatting: .string(formatting ? "on" : "off"),
        ])
    }

    public static func transcriptionFailed(_ code: TelemetryErrorCode) -> TelemetryEvent {
        TelemetryEvent(name: .transcriptionFailed, properties: [.errorCode: .string(code.rawValue)])
    }

    public static func modelInstalled(_ id: String) -> TelemetryEvent {
        TelemetryEvent(name: .modelInstalled, properties: [.modelID: .string(TelemetrySanitizer.identifier(id))])
    }

    public static func modelUninstalled(_ id: String) -> TelemetryEvent {
        TelemetryEvent(name: .modelUninstalled, properties: [.modelID: .string(TelemetrySanitizer.identifier(id))])
    }

    public static func meetingStarted(engine: SpeechEngine, modelID: String) -> TelemetryEvent {
        TelemetryEvent(name: .meetingStarted, properties: [
            .engine: .string(engine.rawValue),
            .modelID: .string(modelIdentifier(modelID, engine: engine)),
        ])
    }

    public static func meetingStopped(duration: TimeInterval) -> TelemetryEvent {
        TelemetryEvent(name: .meetingStopped, properties: [.durationBucket: .string(TelemetryBuckets.duration(duration))])
    }

    /// The setting's name and its chosen enum case, never a value the user typed.
    public static func settingChanged(_ change: TelemetrySettingChange) -> TelemetryEvent {
        TelemetryEvent(name: .settingChanged, properties: [
            .setting: .string(change.key.rawValue),
            .settingValue: .string(TelemetrySanitizer.identifier(change.value)),
        ])
    }

    public static func onboardingStepReached(_ step: Int) -> TelemetryEvent {
        TelemetryEvent(name: .onboardingStep, properties: [.step: .integer(step)])
    }
}

/// An API connection's ID is its connection UUID, which stays the same across
/// opt-outs and would link the two identities; only the engine name is sent.
private func modelIdentifier(_ modelID: String, engine: SpeechEngine) -> String {
    engine == .api ? "api" : TelemetrySanitizer.identifier(modelID)
}

/// Coarse buckets keep counts and durations out of the payload while still
/// showing whether dictation and meetings work for people.
public enum TelemetryBuckets {
    public static func duration(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<5: "under_5s"
        case ..<30: "5_30s"
        case ..<120: "30s_2m"
        case ..<600: "2_10m"
        default: "over_10m"
        }
    }

    public static func words(_ count: Int) -> String {
        switch count {
        case ..<1: "none"
        case 1...10: "1_10"
        case 11...50: "11_50"
        case 51...200: "51_200"
        default: "over_200"
        }
    }
}
