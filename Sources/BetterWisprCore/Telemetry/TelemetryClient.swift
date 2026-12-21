import Foundation

/// Owns the outbound usage queue. Recording an event hops onto the actor, so
/// the main actor and audio callbacks never wait for disk or network work.
/// With a no-op transport (no endpoint configured) the client is inert.
public actor TelemetryClient {
    public static let defaultBatchSize = 20
    public static let defaultRetryDelays: [Duration] = [.seconds(2), .seconds(6), .seconds(18)]
    public static let defaultFlushDelay: Duration = .seconds(60)
    public static let defaultFailureBackoff: Duration = .seconds(300)

    private let store: TelemetryStore
    private let transport: any TelemetryTransport
    private let installID: InstallIdentifier
    private let environment: TelemetryEnvironment
    private let apiKey: String
    private let geoipDisabled: Bool
    private let retryDelays: [Duration]
    private let batchSize: Int
    private let flushDelay: Duration
    private let failureBackoff: Duration
    private let now: @Sendable () -> Date

    private var queue: TelemetryQueue
    private var enabled: Bool
    private var draining: Task<Void, Never>?
    private var scheduledFlush: Task<Void, Never>?
    /// Set after a batch fails, so a rejected or unreachable collector is not
    /// hammered; the queue waits on disk until then or the next launch.
    private var nextAttemptAt: ContinuousClock.Instant?

    public init(store: TelemetryStore,
                transport: any TelemetryTransport,
                installID: InstallIdentifier = InstallIdentifier(),
                environment: TelemetryEnvironment,
                apiKey: String,
                geoipDisabled: Bool = true,
                enabled: Bool,
                retryDelays: [Duration] = TelemetryClient.defaultRetryDelays,
                batchSize: Int = TelemetryClient.defaultBatchSize,
                flushDelay: Duration = TelemetryClient.defaultFlushDelay,
                failureBackoff: Duration = TelemetryClient.defaultFailureBackoff,
                now: @escaping @Sendable () -> Date = { .now }) {
        self.store = store
        self.transport = transport
        self.installID = installID
        self.environment = environment
        self.apiKey = apiKey
        self.geoipDisabled = geoipDisabled
        self.retryDelays = retryDelays
        self.batchSize = max(1, min(batchSize, 100))
        self.flushDelay = flushDelay
        self.failureBackoff = failureBackoff
        self.now = now
        self.enabled = enabled
        if enabled, transport.isAvailable, !apiKey.isEmpty {
            self.queue = store.load()
        } else {
            self.queue = TelemetryQueue()
            store.remove()
        }
    }

    public var isEnabled: Bool { enabled }
    public var queuedEventCount: Int { queue.count }

    public func record(_ event: TelemetryEvent) {
        guard enabled, transport.isAvailable, !apiKey.isEmpty else { return }
        queue.append(event, at: now())
        persist()
        if queue.count >= batchSize {
            beginDrain(sendingEverything: false)
        } else {
            scheduleFlush()
        }
    }

    /// Turning telemetry off stops every send at once and deletes what is
    /// queued, plus the install identifier, so turning it back on starts over.
    public func setEnabled(_ enabled: Bool) {
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        if enabled {
            beginDrain(sendingEverything: false)
            return
        }
        scheduledFlush?.cancel()
        scheduledFlush = nil
        draining?.cancel()
        draining = nil
        queue.removeAll()
        store.remove()
        try? installID.remove()
    }

    /// Sends everything queued, waiting at most `timeout` (used on quit).
    /// Whatever is not acknowledged stays in the queue for the next launch.
    public func flush(timeout: Duration = .seconds(2)) async {
        guard enabled, transport.isAvailable, !apiKey.isEmpty, !queue.isEmpty else { return }
        let started = ContinuousClock.now
        while enabled, transport.isAvailable, !queue.isEmpty,
              started.duration(to: .now) < timeout, !Task.isCancelled {
            guard beginDrain(sendingEverything: true) != nil else { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        if !queue.isEmpty { draining?.cancel() }
    }

    @discardableResult
    private func beginDrain(sendingEverything: Bool) -> Task<Void, Never>? {
        if let draining { return draining }
        guard enabled, transport.isAvailable, !apiKey.isEmpty, !queue.isEmpty else { return nil }
        if let nextAttemptAt, ContinuousClock.now < nextAttemptAt { return nil }
        scheduledFlush?.cancel()
        scheduledFlush = nil
        let task = Task { await self.performDrain(sendingEverything: sendingEverything) }
        draining = task
        return task
    }

    private func performDrain(sendingEverything: Bool) async {
        defer {
            draining = nil
            rescheduleIfNeeded()
        }
        while enabled, transport.isAvailable, !Task.isCancelled, !queue.isEmpty {
            // A batch threshold sends full batches and leaves the remainder for
            // the debounce or quit; an explicit flush sends the remainder too.
            guard sendingEverything || queue.count >= batchSize else { return }
            let records = queue.batch(limit: batchSize)
            guard !records.isEmpty, let identifier = try? installID.resume() else { return }
            let payload = TelemetryPayload(apiKey: apiKey, installID: identifier, environment: environment,
                                           records: records, geoipDisabled: geoipDisabled)
            do {
                try await send(payload)
                nextAttemptAt = nil
            } catch {
                nextAttemptAt = ContinuousClock.now + failureBackoff
                return
            }
            queue.remove(Set(records.map(\.id)))
            persist()
        }
    }

    private func send(_ payload: TelemetryPayload) async throws {
        var attempt = 0
        while true {
            do {
                try await transport.send(payload)
                return
            } catch {
                guard attempt < retryDelays.count, TelemetryError.isRetryable(error), !Task.isCancelled else { throw error }
                let delay = retryDelays[attempt]
                attempt += 1
                try? await Task.sleep(for: delay)
                if Task.isCancelled { throw error }
            }
        }
    }

    private func scheduleFlush() {
        guard scheduledFlush == nil else { return }
        let delay = flushDelay
        scheduledFlush = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self.scheduledFlush = nil
            // The timer exists to send the remainder a threshold drain leaves.
            if self.beginDrain(sendingEverything: true) == nil { self.rescheduleIfNeeded() }
        }
    }

    /// A part-full queue must keep its timer, whether the last drain stopped
    /// below the batch size or a failure pushed the next attempt back.
    private func rescheduleIfNeeded() {
        guard enabled, transport.isAvailable, !queue.isEmpty, scheduledFlush == nil else { return }
        scheduleFlush()
    }

    private func persist() {
        try? store.save(queue)
    }
}
