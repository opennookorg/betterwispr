import Foundation

/// One batch on the wire. The install identifier is the only ID in it.
public struct TelemetryPayload: Codable, Equatable, Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public let name: String
        public let occurredAt: Date
        public let properties: [String: TelemetryValue]

        public init(_ record: TelemetryRecord) {
            name = record.event.name.rawValue
            occurredAt = record.occurredAt
            properties = Dictionary(uniqueKeysWithValues: record.event.properties.map { ($0.key.rawValue, $0.value) })
        }
    }

    public let installID: String
    public let appVersion: String
    public let macosVersion: String
    public let architecture: String
    public let events: [Event]

    public init(installID: String, environment: TelemetryEnvironment, records: [TelemetryRecord]) {
        self.installID = installID
        appVersion = environment.appVersion
        macosVersion = environment.osVersion
        architecture = environment.architecture
        events = records.map(Event.init)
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

/// The transport shipped until a backend exists.
public struct NoOpTelemetryTransport: TelemetryTransport {
    public init() {}
    public var isAvailable: Bool { false }
    public func send(_ payload: TelemetryPayload) async throws {}
}

/// Posts one JSON batch. It never retries or reads a response body; the client
/// owns retries and keeps unacknowledged events queued.
public struct HTTPTelemetryTransport: TelemetryTransport {
    private let endpoint: URL
    private let writeKey: String
    private let session: URLSession

    public init(endpoint: URL, writeKey: String, timeout: TimeInterval = 15) {
        self.endpoint = endpoint
        self.writeKey = writeKey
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
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(writeKey)", forHTTPHeaderField: "Authorization")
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
