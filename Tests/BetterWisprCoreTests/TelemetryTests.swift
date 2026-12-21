import Foundation
import Testing
@testable import BetterWisprCore
@testable import BetterWispr

// MARK: - Helpers

/// Stands in for the network and records what it was asked to send.
actor StubTransport: TelemetryTransport {
    let isAvailable: Bool
    private(set) var payloads: [TelemetryPayload] = []
    private(set) var attempts = 0
    private var failures: Int
    private let error: TelemetryError
    private let delay: Duration?

    init(isAvailable: Bool = true, failures: Int = 0, error: TelemetryError = .httpStatus(503), delay: Duration? = nil) {
        self.isAvailable = isAvailable
        self.failures = failures
        self.error = error
        self.delay = delay
    }

    func send(_ payload: TelemetryPayload) async throws {
        attempts += 1
        if let delay { try await Task.sleep(for: delay) }
        if failures > 0 {
            failures -= 1
            throw error
        }
        payloads.append(payload)
    }
}

/// The keychain, in memory, so tests never touch the login keychain.
final class MemorySecrets: TelemetrySecretStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    init(value: String? = nil) {
        self.value = value
    }

    var stored: String? { lock.withLock { value } }

    func read() throws -> String? { lock.withLock { value } }

    func write(_ value: String) throws { lock.withLock { self.value = value } }

    func delete() throws { lock.withLock { value = nil } }
}

private func temporaryStore() -> (store: TelemetryStore, folder: URL) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return (TelemetryStore(directory: folder), folder)
}

private let environment = TelemetryEnvironment(appVersion: "0.1.6", osVersion: "14.5", architecture: "arm64")

private func makeClient(_ store: TelemetryStore, _ transport: any TelemetryTransport,
                        secrets: MemorySecrets = MemorySecrets(),
                        enabled: Bool = true,
                        retryDelays: [Duration] = [.milliseconds(1), .milliseconds(1)],
                        batchSize: Int = 20,
                        flushDelay: Duration = .seconds(600)) -> TelemetryClient {
    TelemetryClient(store: store,
                    transport: transport,
                    installID: InstallIdentifier(storage: secrets),
                    environment: environment,
                    apiKey: "phc_test",
                    enabled: enabled,
                    retryDelays: retryDelays,
                    batchSize: batchSize,
                    flushDelay: flushDelay,
                    now: { Date(timeIntervalSince1970: 1_700_000_000) })
}

// MARK: - Redaction boundary

@Test func identifiersAreCutToIdentifierShape() {
    #expect(TelemetrySanitizer.identifier("whisper-large-v3") == "whisper-large-v3")
    #expect(TelemetrySanitizer.identifier("gpt-4o-transcribe") == "gpt-4o-transcribe")
    #expect(TelemetrySanitizer.identifier("this is my dictation text") == "this")
    #expect(TelemetrySanitizer.identifier("/Users/kartik/Documents/secret.txt") == "unknown")
    #expect(TelemetrySanitizer.identifier("key=sk-live-123") == "key")
    #expect(TelemetrySanitizer.identifier(String(repeating: "a", count: 200)).count == TelemetrySanitizer.maximumIdentifierLength)
}

@Test func everyEventCarriesOnlyCoarseWhitelistedProperties() {
    let events: [TelemetryEvent] = [
        .appLaunched(TelemetryEnvironment(appVersion: "0.1.6 (1234)", osVersion: "14.5", architecture: "arm64")),
        .dictationCompleted(duration: 12, wordCount: 40, engine: .parakeet, modelID: "parakeet-ultra", formatting: true),
        .transcriptionFailed(.rateLimited),
        .modelInstalled("parakeet"),
        .modelUninstalled("built-in"),
        .meetingStarted(engine: .parakeet, modelID: "sarvam/saarika"),
        .meetingStopped(duration: 900),
        .settingChanged(TelemetrySettingChange(.cleanup, value: "medium")),
        .onboardingStepReached(2),
    ]
    let whitelist = Set(TelemetryProperty.allCases.map(\.rawValue))
    for event in events {
        #expect(Set(event.properties.keys.map(\.rawValue)).isSubset(of: whitelist))
        for value in event.properties.values {
            guard case .string(let text) = value else { continue }
            #expect(text.count <= TelemetrySanitizer.maximumIdentifierLength)
            #expect(!text.contains(" "), "An event value could carry a sentence: \(text)")
        }
    }
    // An API connection ID is a UUID that survives opt-out, so only the engine
    // name is sent for it.
    let apiDictation = TelemetryEvent.dictationCompleted(duration: 5, wordCount: 5, engine: .api,
                                                         modelID: "connection-5E3B7A5C-1111-2222-3333-444455556666", formatting: false)
    let apiMeeting = TelemetryEvent.meetingStarted(engine: .api, modelID: "connection-5E3B7A5C-1111-2222-3333-444455556666")
    #expect(apiDictation.properties[.modelID] == TelemetryValue.string("api"))
    #expect(apiMeeting.properties[.modelID] == TelemetryValue.string("api"))

    // The build number in a version string is cut off, and a model ID with a
    // path separator cannot smuggle a path through.
    #expect(events[0].properties[.appVersion] == TelemetryValue.string("0.1.6"))
    #expect(events[5].properties[.modelID] == TelemetryValue.string("sarvam"))
}

@Test func bucketsAreCoarse() {
    #expect(TelemetryBuckets.duration(0) == "under_5s")
    #expect(TelemetryBuckets.duration(4.9) == "under_5s")
    #expect(TelemetryBuckets.duration(5) == "5_30s")
    #expect(TelemetryBuckets.duration(29.9) == "5_30s")
    #expect(TelemetryBuckets.duration(30) == "30s_2m")
    #expect(TelemetryBuckets.duration(120) == "2_10m")
    #expect(TelemetryBuckets.duration(600) == "over_10m")
    #expect(TelemetryBuckets.words(0) == "none")
    #expect(TelemetryBuckets.words(1) == "1_10")
    #expect(TelemetryBuckets.words(11) == "11_50")
    #expect(TelemetryBuckets.words(51) == "51_200")
    #expect(TelemetryBuckets.words(201) == "over_200")
}

@Test func thePayloadIsOnePostHogBatchWithNoFreeTextField() throws {
    let event = TelemetryEvent.dictationCompleted(duration: 12, wordCount: 40, engine: .parakeet, modelID: "parakeet-ultra", formatting: false)
    let record = TelemetryRecord(event: event, occurredAt: Date(timeIntervalSince1970: 1_700_000_000))
    let payload = TelemetryPayload(apiKey: "phc_test", installID: "install-abc", environment: environment,
                                   records: [record], geoipDisabled: true)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let json = try #require(String(data: encoder.encode(payload), encoding: .utf8))
    #expect(!json.contains("transcript"))
    #expect(!json.contains("\"text\""))
    #expect(json.contains("\"api_key\":\"phc_test\""))
    #expect(json.contains("\"distinct_id\":\"install-abc\""))
    #expect(json.contains("\"event\":\"dictation_completed\""))
    #expect(json.contains("\"duration_bucket\":\"5_30s\""))
    #expect(json.contains("\"formatting\":\"off\""))
    #expect(json.contains("\"$geoip_disable\":true"))
    #expect(json.contains("\"app_version\":\"0.1.6\""))
}

@Test func onlyWhitelistedSettingKeysAreReported() {
    var previous = AppSettings()
    var current = previous
    current.theme = .light
    current.cleanup = .medium
    current.telemetryEnabled = false
    current.notesModel = "a private model name"
    current.excludedCalendarIDs = ["private-calendar"]
    let changes = TelemetrySettingsDiff.changes(from: previous, to: current)
    #expect(Set(changes.map(\.key)) == Set([.theme, .cleanup]))
    #expect(changes.first { $0.key == .theme }?.value == "light")
    #expect(changes.first { $0.key == .cleanup }?.value == "medium")

    previous = current
    #expect(TelemetrySettingsDiff.changes(from: previous, to: current).isEmpty)
}

// MARK: - Queue

@Test func theQueueIsBoundedAndKeepsTheNewestEvents() {
    var queue = TelemetryQueue()
    let ids = (0..<600).map { _ in UUID() }
    for id in ids {
        queue.append(TelemetryRecord(id: id, event: .transcriptionFailed(.network), occurredAt: .now))
    }
    #expect(queue.count == TelemetryQueue.maximumCount)
    #expect(queue.records.first?.id == ids[100])
    #expect(queue.records.last?.id == ids[599])
    #expect(queue.batch(limit: 10).count == 10)
    #expect(queue.batch(limit: 0).isEmpty)
    queue.remove([ids[599]])
    #expect(queue.records.last?.id == ids[598])
}

@Test func theQueueSurvivesBeingSavedAndLoaded() throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    var queue = TelemetryQueue()
    queue.append(.onboardingStepReached(1), at: Date(timeIntervalSince1970: 1_700_000_000))
    try store.save(queue)
    #expect(store.load() == queue)

    try Data("not a queue".utf8).write(to: store.fileURL)
    #expect(store.load().isEmpty)
}

// MARK: - Client

@Test func queuedEventsAreSentInBatches() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport()
    let secrets = MemorySecrets()
    let client = makeClient(store, transport, secrets: secrets)

    for _ in 0..<45 { await client.record(.onboardingStepReached(1)) }
    await client.flush()

    let payloads = await transport.payloads
    #expect(payloads.count <= 3)
    #expect(payloads.allSatisfy { $0.batch.count <= 20 })
    #expect(payloads.reduce(0) { $0 + $1.batch.count } == 45)
    #expect(payloads[0].apiKey == "phc_test")
    #expect(payloads[0].batch[0].distinctID == secrets.stored)
    #expect(payloads[0].batch[0].properties["app_version"] == TelemetryValue.string("0.1.6"))
    #expect(payloads[0].batch[0].timestamp == Date(timeIntervalSince1970: 1_700_000_000))
    #expect(await client.queuedEventCount == 0)
    #expect(store.load().isEmpty)
}

@Test func aFailedBatchIsRetriedButBounded() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport(failures: 2)
    let client = makeClient(store, transport)

    await client.record(.transcriptionFailed(.network))
    await client.flush()

    #expect(await transport.attempts == 3)
    #expect(await transport.payloads.count == 1)
    #expect(await client.queuedEventCount == 0)
}

@Test func anExhaustedBatchStaysQueuedForTheNextLaunch() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport(failures: 10)
    let client = makeClient(store, transport, retryDelays: [.milliseconds(1)])

    await client.record(.transcriptionFailed(.network))
    await client.flush()

    #expect(await transport.attempts == 2)
    #expect(await client.queuedEventCount == 1)
    #expect(store.load().count == 1)
}

@Test func aRejectedBatchIsNotRetried() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport(failures: 1, error: .httpStatus(400))
    let client = makeClient(store, transport)

    await client.record(.transcriptionFailed(.network))
    await client.flush()

    #expect(await transport.attempts == 1)
    #expect(await client.queuedEventCount == 1)
}

@Test func flushingStopsAtTheTimeoutAndKeepsEventsQueued() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport(delay: .seconds(10))
    let client = makeClient(store, transport)

    await client.record(.transcriptionFailed(.network))
    let started = ContinuousClock.now
    await client.flush(timeout: .milliseconds(50))
    #expect(started.duration(to: .now) < .seconds(3))
    #expect(await client.queuedEventCount == 1)
    #expect(await transport.payloads.isEmpty)
}

@Test func queuedEventsSurviveARelaunch() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport()
    let first = makeClient(store, transport)
    await first.record(.meetingStopped(duration: 90))
    #expect(store.load().count == 1)

    let second = makeClient(store, transport)
    #expect(await second.queuedEventCount == 1)
    await second.flush()
    #expect(await transport.payloads.count == 1)
    #expect(store.load().isEmpty)
}

@Test func aScheduledFlushSendsAPartialBatch() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport()
    let client = makeClient(store, transport, flushDelay: .milliseconds(30))

    await client.record(.transcriptionFailed(.network))
    let deadline = ContinuousClock.now + .seconds(3)
    while await transport.payloads.isEmpty, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }

    let payloads = await transport.payloads
    let queued = await client.queuedEventCount
    #expect(payloads.count == 1)
    #expect(payloads.first?.batch.count == 1)
    #expect(queued == 0)
}

// MARK: - Opt-out

@Test func turningTelemetryOffStopsSendingAndDeletesQueuedEvents() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport()
    let secrets = MemorySecrets()
    let client = makeClient(store, transport, secrets: secrets)

    await client.record(.appLaunched(environment))
    await client.flush()
    let firstID = try #require(secrets.stored)

    await client.record(.transcriptionFailed(.network))
    #expect(await client.queuedEventCount == 1)

    await client.setEnabled(false)
    #expect(await client.queuedEventCount == 0)
    #expect(store.load().isEmpty)
    #expect(secrets.stored == nil)
    #expect(await client.isEnabled == false)

    // Recording while off does nothing at all.
    await client.record(.transcriptionFailed(.network))
    await client.flush()
    #expect(await client.queuedEventCount == 0)
    #expect(await transport.payloads.count == 1)

    // Turning it back on starts from a new install identifier.
    await client.setEnabled(true)
    await client.record(.onboardingStepReached(1))
    await client.flush()
    let payloads = await transport.payloads
    #expect(payloads.count == 2)
    #expect(payloads[1].batch[0].distinctID != firstID)
    #expect(payloads[1].batch[0].distinctID == secrets.stored)
}

@Test func aClientStartedOffIsInert() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = StubTransport()
    let client = makeClient(store, transport, enabled: false)

    await client.record(.appLaunched(environment))
    await client.flush()
    #expect(await client.queuedEventCount == 0)
    #expect(await transport.payloads.isEmpty)
    #expect(FileManager.default.fileExists(atPath: store.fileURL.path) == false)
}

@Test func aNoOpTransportKeepsEverythingOnTheMachine() async throws {
    let (store, folder) = temporaryStore()
    defer { try? FileManager.default.removeItem(at: folder) }
    let client = makeClient(store, NoOpTelemetryTransport())

    await client.record(.appLaunched(environment))
    await client.flush()
    #expect(await client.queuedEventCount == 0)
    #expect(FileManager.default.fileExists(atPath: store.fileURL.path) == false)
}

// MARK: - Install identifier

@Test func theInstallIdentifierIsARandomUUIDThatIsReplacedWhenItIsNot() throws {
    let secrets = MemorySecrets()
    let identifier = InstallIdentifier(storage: secrets)
    let first = try identifier.resume()
    #expect(UUID(uuidString: first) != nil)
    let second = try identifier.resume()
    #expect(second == first)


    let other = InstallIdentifier(storage: MemorySecrets(value: "not-a-uuid"))
    let replaced = try other.resume()
    #expect(UUID(uuidString: replaced) != nil)

    try identifier.remove()
    #expect(secrets.stored == nil)
}

// MARK: - Configuration

@Test func telemetryIsConfiguredOnlyWithAPostHogKeyAndHost() {
    let host = URL(string: "https://us.i.posthog.com")
    #expect(TelemetryConfiguration(host: host, apiKey: "phc_test").isConfigured)
    #expect(TelemetryConfiguration(host: host, apiKey: "phc_test").batchURL?.absoluteString == "https://us.i.posthog.com/batch/")
    #expect(TelemetryConfiguration(host: URL(string: "https://us.i.posthog.com/"), apiKey: "phc_test").batchURL?.absoluteString == "https://us.i.posthog.com/batch/")
    #expect(!TelemetryConfiguration(host: URL(string: "http://us.i.posthog.com"), apiKey: "phc_test").isConfigured)
    #expect(TelemetryConfiguration(host: URL(string: "http://127.0.0.1:8080"), apiKey: "phc_test").isConfigured)
    #expect(!TelemetryConfiguration(host: host, apiKey: "").isConfigured)
    #expect(!TelemetryConfiguration(host: nil, apiKey: "phc_test").isConfigured)

    let fromEnvironment = TelemetryConfiguration.current(environment: [
        TelemetryConfiguration.apiKeyEnvironmentKey: "phc_test",
        TelemetryConfiguration.hostEnvironmentKey: "https://us.i.posthog.com",
    ])
    #expect(fromEnvironment.isConfigured)
    #expect(fromEnvironment.geoipDisabled)
    let allowedGeoIP = TelemetryConfiguration.current(environment: [
        TelemetryConfiguration.apiKeyEnvironmentKey: "phc_test",
        TelemetryConfiguration.hostEnvironmentKey: "https://us.i.posthog.com",
        TelemetryConfiguration.geoipEnvironmentKey: "false",
    ])
    #expect(!allowedGeoIP.geoipDisabled)
    #expect(TelemetryConfiguration.current(environment: [:]).isConfigured == false)
}

// MARK: - Setting

@Test func aWorkspaceSavedBeforeTelemetryLoadsWithTelemetryOn() throws {
    let saved = #"{"autoPaste":true,"language":"auto","launchAtLogin":false,"saveHistory":true,"selectedModelID":"parakeet-v3","showCapsule":true,"silenceThreshold":0.002}"#
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data(saved.utf8))
    #expect(settings.telemetryEnabled)

    var off = settings
    off.telemetryEnabled = false
    let reloaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off))
    #expect(reloaded.telemetryEnabled == false)
}

// MARK: - App model

@Test @MainActor func theAppModelBuildsItsReporterFromSavedSettings() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = LocalStore(directory: folder)
    var state = SavedState()
    state.settings.telemetryEnabled = false
    try store.save(state)

    let model = AppModel(store: store, startsServices: false)
    #expect(model.settings.telemetryEnabled == false)
    #expect(!model.telemetry.isSwitchedOn)
}

@Test @MainActor func theAppModelStartsTelemetryOnForANewWorkspace() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = AppModel(store: LocalStore(directory: folder), startsServices: false)

    #expect(model.settings.telemetryEnabled)
    #expect(model.telemetry.isSwitchedOn)
    // The test bundle configures no PostHog key, so nothing may be sent.
    #expect(!model.telemetry.isActive)
}

@Test @MainActor func anUnreadableWorkspaceNeverReenablesTelemetry() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = LocalStore(directory: folder)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }
    var state = SavedState()
    state.settings.telemetryEnabled = true
    try store.save(state)
    let broken = Data("{\"version\":1,\"settings\":".utf8)
    try broken.write(to: store.stateURL)

    // The opt-out could not be read, so losing the file must count as off.
    let model = AppModel(store: store, startsServices: false)
    #expect(!model.telemetry.isSwitchedOn)
    #expect(!model.settings.telemetryEnabled)

    // A later settings save must not turn it back on, and must not overwrite it.
    model.saveSettings()
    #expect(!model.telemetry.isSwitchedOn)
    let untouched = try Data(contentsOf: store.stateURL)
    #expect(untouched == broken)

    // Turning it on cannot stick while the choice cannot be saved.
    model.settings.telemetryEnabled = true
    model.saveSettings()
    #expect(!model.settings.telemetryEnabled)
    #expect(!model.telemetry.isSwitchedOn)

    // Losing the file also means no baseline, so defaults are never reported as
    // edits. The next readable launch starts its diff from the saved settings.
    #expect(model.pendingTelemetryChanges.isEmpty)
    var saved = SavedState()
    saved.settings.theme = .light
    saved.settings.cleanup = .medium
    try store.save(saved)

    let next = AppModel(store: store, startsServices: false)
    #expect(next.pendingTelemetryChanges.isEmpty)
    next.settings.cleanup = .none
    #expect(next.pendingTelemetryChanges.map(\.key) == [.cleanup])
}
