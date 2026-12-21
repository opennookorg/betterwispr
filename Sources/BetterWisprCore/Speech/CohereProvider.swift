import CoreML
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

    /// The FluidAudio checkpoint a catalog model runs, or nil for a model of another engine.
    nonisolated static func checkpoint(for model: SpeechModel) -> CohereAsrConfig.Model? {
        guard model.engine == .cohere else { return nil }
        return switch model.modelName {
        case "cohere-transcribe-03-2026": .transcribeMarch2026
        case "cohere-transcribe-2.0-nano": .transcribe2Nano
        case "cohere-transcribe-2.0": .transcribe2
        default: nil
        }
    }

    /// The files a checkpoint loads. 03-2026 keeps the 108-slot decoder its installations downloaded, which FluidAudio no longer picks by default;
    /// the 2.0 models load the exports that square with `x * x`, because the earlier ones decode garbage on some Neural Engines.
    nonisolated static func requiredFiles(for checkpoint: CohereAsrConfig.Model) -> Set<String> {
        checkpoint == .transcribeMarch2026
            ? ModelNames.CohereTranscribe.requiredModelsV2
            : [ModelNames.CohereTranscribe.encoderV3CompiledFile, ModelNames.CohereTranscribe.decoderCacheExternalV4CompiledFile, ModelNames.CohereTranscribe.vocab]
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
        return (requiredFiles(for: checkpoint) + [".betterwispr-installed"]).allSatisfy { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
    }

    /// The language a checkpoint is told for a saved setting, or nil to have it detect one. Only the 2.0 models detect; for 03-2026 automatic or
    /// unsupported settings use the first supported system language, else English.
    nonisolated static func language(for identifier: String?, checkpoint: CohereAsrConfig.Model,
                                     preferred: [String] = Locale.preferredLanguages) -> CohereAsrConfig.Language? {
        let supported = { (identifier: String?) in SpeechModel.engineLanguage(identifier).flatMap(CohereAsrConfig.Language.init(rawValue:)) }
        if let language = supported(identifier) { return language }
        if checkpoint.detectsLanguage { return nil }
        return preferred.lazy.compactMap(supported).first ?? .english
    }

    public func prepare(model: SpeechModel, download: Bool) async throws {
        guard let checkpoint = Self.checkpoint(for: model) else { throw SpeechError.invalidModel }
        guard !preparing, transcriptionTask == nil else { throw SpeechError.busy }
        if loaded?.checkpoint == checkpoint { onProgress?(1); return }
        preparing = true
        defer { preparing = false }
        try Task.checkCancellation()
        let folder = Self.folder(for: checkpoint, modelsDirectory: modelsDirectory)
        let original = checkpoint == .transcribeMarch2026
        if download && !Self.isInstalled(model, modelsDirectory: modelsDirectory) {
            let base = modelsDirectory.appending(path: "Cohere", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            onProgress?(0)
            let progress = onProgress
            try await ModelHub.download(checkpoint.repo, to: base, variant: original ? "v2" : nil) { value in
                let fraction = ParakeetProvider.downloadedFraction(value) * 0.9
                Task { @MainActor in progress?(fraction) }
            }
            try Task.checkCancellation()
        }
        guard download || Self.isInstalled(model, modelsDirectory: modelsDirectory) else { throw SpeechError.modelNotInstalled(model.name) }
        onProgress?(0.95)
        // Another Cohere model must leave memory before this one loads; the largest holds about 4 GB.
        loaded = nil
        // 03-2026 keeps the compute units it loaded with before FluidAudio's default moved to the Neural Engine alone, which made each of its
        // windows far slower when measured (docs/testing.md). The 2.0 models take that default, which keeps their memory low.
        // Each checkpoint has its own call with constant arguments: an optimized build passed `.v2` to the 2.0 models when one call chose
        // between `.v2` and nil, and then looked for a decoder file they don't have (docs/testing.md).
        let models = if original {
            try await CoherePipeline.loadModels(
                encoderDir: folder, decoderDir: folder, vocabDir: folder, model: checkpoint,
                decoderVariant: .v2, computeUnits: .all, wordTimestamps: false)
        } else {
            try await CoherePipeline.loadModels(
                encoderDir: folder, decoderDir: folder, vocabDir: folder, model: checkpoint, wordTimestamps: false)
        }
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
            if checkpoint != .transcribeMarch2026 {
                // The 2.0 decoders hold a full 35-second window, so FluidAudio's own overlapping windows replace the short ones below.
                // Windows without a sound are skipped: Cohere Transcribe 2 writes a sentence for digital silence.
                let result = try await pipeline.transcribeLong(audio: samples, models: models, language: cohereLanguage, skipSilentWindows: true)
                try Task.checkCancellation()
                return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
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

    /// Splits audio into windows of at most 15 seconds, each ending at the quietest tenth of a second in its last 3 seconds, so the 03-2026 decoder's 98-token limit never cuts speech off.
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
