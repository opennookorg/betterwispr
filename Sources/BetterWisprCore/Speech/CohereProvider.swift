import FluidAudio
import Foundation

@MainActor
public final class CohereProvider: SpeechProvider {
    public var onProgress: (@MainActor @Sendable (Double) -> Void)?
    public var onPartialTranscript: (@MainActor @Sendable (String) -> Void)?
    private let modelsDirectory: URL
    private var loaded: (checkpoint: CohereAsrConfig.Model, pipeline: CoherePipeline, models: CoherePipeline.LoadedModels)?
    private var preparing = false
    private var transcriptionTask: Task<String, any Error>?

    nonisolated static func checkpoint(for model: SpeechModel) -> CohereAsrConfig.Model? {
        switch model {
        case .cohereTranscribe: .transcribeMarch2026
        case .cohereTranscribe2Nano: .transcribe2Nano
        default: nil
        }
    }

    public init(modelsDirectory: URL = WhisperKitProvider.defaultModelsDirectory) {
        self.modelsDirectory = modelsDirectory
    }

    /// Whether this Mac's Core ML can load the INT8 encoder, which needs macOS 15.
    public nonisolated static var runsOnThisMac: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0))
    }

    nonisolated static func folder(for checkpoint: CohereAsrConfig.Model, modelsDirectory: URL) -> URL {
        modelsDirectory.appending(path: "Cohere/\(checkpoint.repo.folderName)", directoryHint: .isDirectory)
    }

    public static func isInstalled(_ model: SpeechModel, modelsDirectory: URL = WhisperKitProvider.defaultModelsDirectory) -> Bool {
        guard let checkpoint = checkpoint(for: model) else { return false }
        let folder = folder(for: checkpoint, modelsDirectory: modelsDirectory)
        // Existing installs use the v2 decoder, even though FluidAudio now defaults to v3.
        let requiredFiles = checkpoint == .transcribeMarch2026
            ? ModelNames.CohereTranscribe.requiredModelsV2
            : ModelNames.CohereTranscribe.requiredModelsWithWordTimestamps
        return (requiredFiles + [".betterwispr-installed"]).allSatisfy { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
    }

    nonisolated static func language(for identifier: String?, checkpoint: CohereAsrConfig.Model,
                                     preferred: [String] = Locale.preferredLanguages) -> CohereAsrConfig.Language? {
        if let code = SpeechModel.engineLanguage(identifier), let language = CohereAsrConfig.Language(rawValue: code) {
            return language
        }
        if checkpoint.detectsLanguage { return nil }
        return preferred.lazy.compactMap { SpeechModel.engineLanguage($0).flatMap(CohereAsrConfig.Language.init(rawValue:)) }.first ?? .english
    }

    public func prepare(model: SpeechModel, download: Bool) async throws {
        guard let checkpoint = Self.checkpoint(for: model) else { throw SpeechError.invalidModel }
        guard !preparing, transcriptionTask == nil else { throw SpeechError.busy }
        if loaded?.checkpoint == checkpoint { onProgress?(1); return }
        loaded = nil
        preparing = true
        defer { preparing = false }
        try Task.checkCancellation()
        let folder = Self.folder(for: checkpoint, modelsDirectory: modelsDirectory)
        let legacy = checkpoint == .transcribeMarch2026
        if download && !Self.isInstalled(model, modelsDirectory: modelsDirectory) {
            let base = modelsDirectory.appending(path: "Cohere", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            onProgress?(0)
            let progress = onProgress
            try await ModelHub.download(checkpoint.repo, to: base, variant: legacy ? "v2" : nil) { value in
                let fraction = ParakeetProvider.downloadedFraction(value) * 0.9
                Task { @MainActor in progress?(fraction) }
            }
            try Task.checkCancellation()
        }
        guard download || Self.isInstalled(model, modelsDirectory: modelsDirectory) else { throw SpeechError.modelNotInstalled(model.name) }
        onProgress?(0.95)
        let models = try await CoherePipeline.loadModels(
            encoderDir: folder, decoderDir: folder, vocabDir: folder, model: checkpoint,
            decoderVariant: legacy ? .v2 : checkpoint.defaultDecoderVariant, wordTimestamps: false)
        try Task.checkCancellation()
        if download {
            try Data(model.modelName.utf8).write(to: folder.appending(path: ".betterwispr-installed"), options: .atomic)
        }
        loaded = (checkpoint, CoherePipeline(), models)
        onProgress?(1)
    }

    public func transcribe(audioURL: URL, language: String?, vocabulary: [String]) async throws -> String {
        guard audioURL.isFileURL, FileManager.default.fileExists(atPath: audioURL.path) else { throw SpeechError.audioUnavailable }
        guard let (checkpoint, pipeline, models) = loaded, !preparing else { throw SpeechError.notPrepared }
        if let cancelled = transcriptionTask, cancelled.isCancelled {
            _ = try? await cancelled.value
            if transcriptionTask == cancelled { transcriptionTask = nil }
        }
        guard transcriptionTask == nil else { throw SpeechError.busy }
        try Task.checkCancellation()
        let cohereLanguage = Self.language(for: language, checkpoint: checkpoint)
        let task = Task { () async throws -> String in
            let samples = try await Self.samples(of: audioURL)
            var texts: [String] = []
            for window in Self.windows(in: samples) {
                try Task.checkCancellation()
                let result = try await pipeline.transcribe(audio: Array(samples[window]), models: models, language: cohereLanguage, noRepeatNgram: Self.repeatedPhraseLength)
                texts.append(result.text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            try Task.checkCancellation()
            return texts.filter { !$0.isEmpty }.joined(separator: " ")
        }
        transcriptionTask = task
        defer { if transcriptionTask == task { transcriptionTask = nil } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// Longer than any phrase a speaker repeats on purpose, so the decoder only blocks runaway loops.
    nonisolated static let repeatedPhraseLength = 8

    /// Splits audio into windows of at most 15 seconds, each ending at the quietest tenth of a second in its last 3 seconds, so the decoder's 98-token limit never cuts speech off.
    nonisolated static func windows(in samples: [Float], sampleRate: Int = 16_000) -> [Range<Int>] {
        let count = samples.count
        let longest = 15 * sampleRate, search = 3 * sampleRate, frame = sampleRate / 10
        var windows: [Range<Int>] = []
        var start = 0
        while count - start > longest {
            let cuts = stride(from: start + longest - search, through: start + longest - frame, by: frame)
            let cut = cuts.min { energy(samples[$0..<$0 + frame]) < energy(samples[$1..<$1 + frame]) }.map { $0 + frame / 2 } ?? start + longest
            windows.append(start..<cut)
            start = cut
        }
        if start < count { windows.append(start..<count) }
        return windows
    }

    private nonisolated static func energy(_ frame: ArraySlice<Float>) -> Float {
        frame.reduce(0) { $0 + $1 * $1 }
    }

    @concurrent
    private nonisolated static func samples(of audioURL: URL) async throws -> [Float] {
        let samples = try AudioConverter().resampleAudioFile(audioURL)
        try Task.checkCancellation()
        guard !samples.isEmpty else { throw SpeechError.emptyAudio }
        return samples
    }

    public func cancel() {
        transcriptionTask?.cancel()
    }
}
