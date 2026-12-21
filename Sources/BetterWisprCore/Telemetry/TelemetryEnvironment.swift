import Foundation

/// What every batch says about the app itself. Coarse by design: a version, a
/// macOS version and a CPU family, never a hostname or a hardware serial.
public struct TelemetryEnvironment: Codable, Equatable, Sendable {
    public var appVersion: String
    public var osVersion: String
    public var architecture: String

    public init(appVersion: String, osVersion: String, architecture: String) {
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.architecture = architecture
    }

    public static func current(bundle: Bundle = .main) -> TelemetryEnvironment {
        TelemetryEnvironment(
            appVersion: bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            osVersion: version(ProcessInfo.processInfo.operatingSystemVersion),
            architecture: architecture)
    }

    /// "14.5" or "14.5.1", without the build number macOS reports elsewhere.
    public static func version(_ version: OperatingSystemVersion) -> String {
        version.patchVersion == 0
            ? "\(version.majorVersion).\(version.minorVersion)"
            : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    public static var architecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }
}
