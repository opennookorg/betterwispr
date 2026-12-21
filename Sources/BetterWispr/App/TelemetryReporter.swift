import BetterWisprCore
import Foundation

/// Bridges the app to `TelemetryClient`. Every call hops off the main actor, so
/// recording an event never blocks a dictation, an audio callback or a view.
@MainActor
final class TelemetryReporter {
    static let flushTimeout: Duration = .seconds(2)

    private let client: TelemetryClient
    private let configured: Bool
    private var enabled: Bool

    init(store: LocalStore, enabled: Bool) {
        let configuration = TelemetryConfiguration.current()
        configured = configuration.isConfigured
        let active = enabled && configuration.isConfigured
        self.enabled = active
        let transport: any TelemetryTransport
        if configuration.isConfigured, let batchURL = configuration.batchURL, let apiKey = configuration.apiKey {
            transport = HTTPTelemetryTransport(batchURL: batchURL)
            client = TelemetryClient(store: TelemetryStore(directory: store.directory),
                                     transport: transport,
                                     environment: .current(),
                                     apiKey: apiKey,
                                     geoipDisabled: configuration.geoipDisabled,
                                     enabled: active)
        } else {
            transport = NoOpTelemetryTransport()
            client = TelemetryClient(store: TelemetryStore(directory: store.directory),
                                     transport: transport,
                                     environment: .current(),
                                     apiKey: "",
                                     enabled: false)
        }
    }

    var isActive: Bool { enabled && configured }

    func record(_ event: TelemetryEvent) {
        guard isActive else { return }
        Task { await client.record(event) }
    }

    func setEnabled(_ value: Bool) {
        let next = value && configured
        guard next != enabled else { return }
        enabled = next
        Task { await client.setEnabled(next) }
    }

    /// Nil when nothing could be sent, so quitting stays instant.
    func flushAtQuit() -> Task<Void, Never>? {
        guard isActive else { return nil }
        return Task { await self.client.flush(timeout: Self.flushTimeout) }
    }
}
