import Foundation

/// Where telemetry goes, in one place, with no key in the repository.
///
/// Supply `POSTHOG_API_KEY` and `POSTHOG_HOST` in the app's environment at
/// launch. The key and host fall back to the empty
/// `BetterWisprTelemetryWriteKey` and `BetterWisprTelemetryEndpoint` values in
/// `Resources/Info.plist`, so a build without both stays inert.
/// `POSTHOG_GEOIP_DISABLE=false` allows PostHog to derive a location from the
/// IP; by default `$geoip_disable` is true on every event.
public struct TelemetryConfiguration: Equatable, Sendable {
    public static let apiKeyEnvironmentKey = "POSTHOG_API_KEY"
    public static let hostEnvironmentKey = "POSTHOG_HOST"
    public static let geoipEnvironmentKey = "POSTHOG_GEOIP_DISABLE"
    public static let writeKeyInfoKey = "BetterWisprTelemetryWriteKey"
    public static let endpointInfoKey = "BetterWisprTelemetryEndpoint"

    /// PostHog's ingest host, without `/batch/`; nil when none is set.
    public let host: URL?
    public let apiKey: String?
    public let geoipDisabled: Bool

    public init(host: URL?, apiKey: String?, geoipDisabled: Bool = true) {
        self.host = host
        self.apiKey = apiKey.flatMap { $0.isEmpty ? nil : $0 }
        self.geoipDisabled = geoipDisabled
    }

    /// `POST <host>/batch/`.
    public var batchURL: URL? {
        guard let host else { return nil }
        var text = host.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text + "/batch/")
    }

    public var isConfigured: Bool {
        guard let host, apiKey != nil else { return false }
        if host.scheme == "https" { return true }
        return host.host == "127.0.0.1" || host.host == "localhost"
    }

    public static func current(bundle: Bundle = .main,
                               environment: [String: String] = ProcessInfo.processInfo.environment) -> TelemetryConfiguration {
        let info = bundle.infoDictionary ?? [:]
        let keyText = environment[apiKeyEnvironmentKey].flatMap { $0.isEmpty ? nil : $0 }
            ?? info[writeKeyInfoKey] as? String
        let hostText = environment[hostEnvironmentKey].flatMap { $0.isEmpty ? nil : $0 }
            ?? info[endpointInfoKey] as? String
        // A location from the IP is off unless the host is told otherwise.
        let allowsGeoIP = ["false", "0"].contains(environment[geoipEnvironmentKey] ?? "")
        return TelemetryConfiguration(host: hostText.flatMap(URL.init(string:)),
                                      apiKey: keyText,
                                      geoipDisabled: !allowsGeoIP)
    }
}
