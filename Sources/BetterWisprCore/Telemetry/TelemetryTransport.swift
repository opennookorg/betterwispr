import Foundation

/// One PostHog ingest batch: `api_key` plus one entry per queued event. The
/// install identifier is the `distinct_id`.
public struct TelemetryPayload: Codable, Equatable, Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public let event: String
        public let distinctID: String
        public let timestamp: Date
        public let properties: [String: TelemetryValue]

        enum CodingKeys: String, CodingKey {
            case event, timestamp, properties
            case distinctID = "distinct_id"
        }

        public init(_ record: TelemetryRecord, installID: String, environment: TelemetryEnvironment, geoipDisabled: Bool) {
            event = record.event.name.rawValue
            distinctID = installID
            timestamp = record.occurredAt
            var properties = Dictionary(uniqueKeysWithValues: record.event.properties.map { ($0.key.rawValue, $0.value) })
            properties["app_version"] = .string(environment.appVersion)
            properties["macos_version"] = .string(environment.osVersion)
            properties["architecture"] = .string(environment.architecture)
            if geoipDisabled { properties["$geoip_disable"] = .bool(true) }
            self.properties = properties
        }
    }

    public let apiKey: String
    public let batch: [Event]

    enum CodingKeys: String, CodingKey {
        case batch
        case apiKey = "api_key"
    }

    public init(apiKey: String, installID: String, environment: TelemetryEnvironment, records: [TelemetryRecord], geoipDisabled: Bool) {
        self.apiKey = apiKey
        batch = records.map { Event($0, installID: installID, environment: environment, geoipDisabled: geoipDisabled) }
    }
}

public enum TelemetryError: Error, Equatable, Sendable {
    case invalidEndpoint
    case httpStatus(Int)
}

/// Where a batch goes. A transport that is not available makes the client
/// inert: nothing is queued and nothing leaves the machine.
public protocol TelemetryTransport: Sendable {
    var isAvailable: Bool { get }
    func send(_ payload: TelemetryPayload) async throws
}

/// The transport shipped until an API key and host exist.
public struct NoOpTelemetryTransport: TelemetryTransport {
    public init() {}
    public var isAvailable: Bool { false }
    public func send(_ payload: TelemetryPayload) async throws {}
}

/// Posts one batch to PostHog ingest. It never retries or reads a response
/// body; the client owns retries and keeps unacknowledged events queued.
public struct HTTPTelemetryTransport: TelemetryTransport {
    private let batchURL: URL
    private let session: URLSession

    public init(batchURL: URL, timeout: TimeInterval = 15) {
        self.batchURL = batchURL
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    public var isAvailable: Bool { true }

    public func send(_ payload: TelemetryPayload) async throws {
        var request = URLRequest(url: batchURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(payload)
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TelemetryError.invalidEndpoint }
        guard (200..<300).contains(http.statusCode) else { throw TelemetryError.httpStatus(http.statusCode) }
    }
}

extension TelemetryError {
    /// A deliberate retry is for a dropped connection, a timeout, a rate limit
    /// or a server error. A rejected request is not retried.
    public static func isRetryable(_ error: any Error) -> Bool {
        if error is CancellationError { return false }
        if let telemetry = error as? TelemetryError {
            switch telemetry {
            case .httpStatus(let code): return code == 429 || (500...599).contains(code)
            case .invalidEndpoint: return false
            }
        }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return true }
        return nsError.code != NSURLErrorCancelled && nsError.code != NSURLErrorUnsupportedURL && nsError.code != NSURLErrorBadURL
    }
}
