import Foundation

/// Where telemetry goes, in one place. Empty Info.plist values (and no
/// environment overrides) keep `NoOpTelemetryTransport` active, so a build
/// ships quiet until a backend exists.
///
/// Set both `BetterWisprTelemetryEndpoint` and `BetterWisprTelemetryWriteKey`
/// in `Resources/Info.plist`, or override them at launch with
/// `BETTERWISPR_TELEMETRY_ENDPOINT` and `BETTERWISPR_TELEMETRY_WRITE_KEY`.
/// The endpoint must be HTTPS, except for a loopback address during development.
public struct TelemetryConfiguration: Equatable, Sendable {
    public static let endpointInfoKey = "BetterWisprTelemetryEndpoint"
    public static let writeKeyInfoKey = "BetterWisprTelemetryWriteKey"
    public static let endpointEnvironmentKey = "BETTERWISPR_TELEMETRY_ENDPOINT"
    public static let writeKeyEnvironmentKey = "BETTERWISPR_TELEMETRY_WRITE_KEY"

    public let endpoint: URL?
    public let writeKey: String?

    public init(endpoint: URL?, writeKey: String?) {
        self.endpoint = endpoint
        self.writeKey = writeKey.flatMap { $0.isEmpty ? nil : $0 }
    }

    public var isConfigured: Bool {
        guard let endpoint, writeKey != nil else { return false }
        if endpoint.scheme == "https" { return true }
        return endpoint.host == "127.0.0.1" || endpoint.host == "localhost"
    }

    public static func current(bundle: Bundle = .main,
                               environment: [String: String] = ProcessInfo.processInfo.environment) -> TelemetryConfiguration {
        let info = bundle.infoDictionary ?? [:]
        let endpointText = environment[endpointEnvironmentKey].flatMap { $0.isEmpty ? nil : $0 }
            ?? info[endpointInfoKey] as? String
        let keyText = environment[writeKeyEnvironmentKey].flatMap { $0.isEmpty ? nil : $0 }
            ?? info[writeKeyInfoKey] as? String
        return TelemetryConfiguration(endpoint: endpointText.flatMap(URL.init(string:)), writeKey: keyText)
    }
}
