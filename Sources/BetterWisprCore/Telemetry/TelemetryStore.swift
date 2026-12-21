import Foundation

/// Queued events survive a quit, so they sit in one small owner-only file next
/// to the workspace. There is nothing to preserve here: a queue that cannot be
/// read is dropped, because it holds nothing but unsent counts.
public struct TelemetryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public init(directory: URL) {
        self.fileURL = directory.appendingPathComponent("telemetry-queue.json")
    }

    public func load() -> TelemetryQueue {
        guard let data = try? Data(contentsOf: fileURL),
              let queue = try? JSONDecoder().decode(TelemetryQueue.self, from: data) else { return TelemetryQueue() }
        return queue
    }

    public func save(_ queue: TelemetryQueue) throws {
        let folder = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(queue).write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
