import Foundation

/// One queued event with the moment it happened, so a batch sent later still
/// carries when the user did it.
public struct TelemetryRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let event: TelemetryEvent
    public let occurredAt: Date

    public init(id: UUID = UUID(), event: TelemetryEvent, occurredAt: Date = .now) {
        self.id = id
        self.event = event
        self.occurredAt = occurredAt
    }
}

/// The on-disk queue. It is bounded so a machine that cannot reach the network
/// never grows a log of the user's activity.
public struct TelemetryQueue: Codable, Equatable, Sendable {
    public static let maximumCount = 500
    public private(set) var records: [TelemetryRecord]

    public init(records: [TelemetryRecord] = []) {
        self.records = Array(records.suffix(Self.maximumCount))
    }

    public var isEmpty: Bool { records.isEmpty }
    public var count: Int { records.count }

    public mutating func append(_ event: TelemetryEvent, at date: Date) {
        append(TelemetryRecord(event: event, occurredAt: date))
    }

    /// The oldest events go first once the queue is full.
    public mutating func append(_ record: TelemetryRecord) {
        records.append(record)
        if records.count > Self.maximumCount {
            records.removeFirst(records.count - Self.maximumCount)
        }
    }

    public func batch(limit: Int) -> [TelemetryRecord] {
        Array(records.prefix(max(0, limit)))
    }

    public mutating func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        records.removeAll { ids.contains($0.id) }
    }

    public mutating func removeAll() {
        records.removeAll()
    }
}
