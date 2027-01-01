import CoreML
import FluidAudio
import Foundation

/// Owns the Cohere Transcribe 2.0 Nano weights and runs recognition off the main actor.
///
/// The keyboard extension is killed while loading this model, so it runs in the Audio Unit
/// extension the keyboard hosts. Loading is coalesced into one task so a preload and a request
/// never load twice.
actor TranscriptionEngine {
    private let pipeline = CoherePipeline()
    private var models: CoherePipeline.LoadedModels?
    private var loadedVariant: ModelVariant?
    private var loading: (variant: ModelVariant, task: Task<CoherePipeline.LoadedModels, Error>)?

    nonisolated static var isLowMemoryDevice: Bool {
        ProcessInfo.processInfo.physicalMemory < 4 * 1_024 * 1_024 * 1_024
    }

    var isLoaded: Bool { models != nil }

    func isLoaded(_ variant: ModelVariant) -> Bool { models != nil && loadedVariant == variant }

    /// Loads the variant, reusing loaded or in-flight weights.
    @discardableResult
    func load(_ variant: ModelVariant) async throws -> CoherePipeline.LoadedModels {
        if let models, loadedVariant == variant { return models }
        if let loading, loading.variant == variant { return try await loading.task.value }
        guard let directory = ModelCatalog.directory(for: variant) else {
            throw CocoaError(.fileNoSuchFile)
        }
        models = nil
        loadedVariant = nil
        // A device with 3 GB or less has the extension killed at ~880 MB, which the Neural
        // Engine and GPU paths reach (the weights are copied for them); the CPU path maps the
        // weights instead and stays well below.
        let units: MLComputeUnits? = Self.isLowMemoryDevice ? .cpuOnly : nil
        let task = Task.detached(priority: .userInitiated) {
            try await CoherePipeline.loadModels(
                encoderDir: directory,
                decoderDir: directory,
                vocabDir: directory,
                model: .transcribe2Nano,
                computeUnits: units,
                wordTimestamps: false
            )
        }
        loading = (variant, task)
        do {
            let loaded = try await task.value
            if loading?.variant == variant {
                models = loaded
                loadedVariant = variant
                loading = nil
            }
            return loaded
        } catch {
            if loading?.variant == variant { loading = nil }
            throw error
        }
    }

    func unload() {
        models = nil
        loadedVariant = nil
        loading?.task.cancel()
        loading = nil
    }

    func transcribe(
        _ audio: [Float],
        variant: ModelVariant,
        language: DictationLanguage,
        clean: Bool
    ) async throws -> String {
        let loaded = try await load(variant)
        let result = try await pipeline.transcribeLong(
            audio: audio,
            models: loaded,
            language: language.cohereLanguage,
            transcriptMode: clean ? .clean : .verbatim,
            chunking: language == .automatic ? .pauseAligned(maxSeconds: 20) : .automatic,
            skipSilentWindows: true
        )
        if result.cappedWindows > 0 {
            SystemLog.notice("engine", L("トークン上限に達した区間が \(result.cappedWindows) 個ありました"))
        }
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension DictationLanguage {
    nonisolated var cohereLanguage: CohereAsrConfig.Language? {
        switch self {
        case .japanese: .japanese
        case .english: .english
        case .automatic: nil
        }
    }
}
