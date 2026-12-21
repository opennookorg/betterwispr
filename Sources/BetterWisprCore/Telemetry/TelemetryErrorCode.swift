import Foundation

/// A coarse reason a dictation failed. Never an error message, which can quote
/// the endpoint, the key or the audio.
public enum TelemetryErrorCode: String, CaseIterable, Sendable {
    case cancelled
    case permissionDenied = "permission_denied"
    case modelUnavailable = "model_unavailable"
    case unsupportedLanguage = "unsupported_language"
    case configuration
    case keychain
    case unauthorized
    case rateLimited = "rate_limited"
    case http
    case network
    case invalidResponse = "invalid_response"
    case emptyAudio = "empty_audio"
    case storage
    case unknown

    public static func classify(_ error: any Error) -> TelemetryErrorCode {
        if error is CancellationError { return .cancelled }
        if let api = error as? SpeechAPIError {
            switch api {
            case .configuration: return .configuration
            case .missingKey, .keychain: return .keychain
            case .http(401), .http(403): return .unauthorized
            case .http(429): return .rateLimited
            case .http: return .http
            case .invalidResponse: return .invalidResponse
            }
        }
        if let speech = error as? SpeechError {
            switch speech {
            case .modelNotInstalled, .invalidModel, .notPrepared, .onDeviceUnavailable, .downloadFailed: return .modelUnavailable
            case .permissionDenied: return .permissionDenied
            case .timedOut: return .network
            case .emptyAudio, .audioUnavailable: return .emptyAudio
            case .busy: return .configuration
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return nsError.code == NSURLErrorCancelled ? .cancelled : .network
        }
        if nsError.domain == NSCocoaErrorDomain { return .storage }
        return .unknown
    }
}
