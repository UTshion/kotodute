import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// Kana-kanji conversion of the composing reading, backed by azooKey's converter and dictionary.
///
/// With a zenz model (`neuralModel`), candidates are re-ranked by the neural engine Zenzai, which
/// also reads the text before the cursor; without one, the dictionary alone converts.
/// The dictionary is read on demand, so creating the engine is cheap until the first request.
/// Learning (preferring candidates chosen before) is only used when a directory is given.
public final class KanaKanjiEngine {
    /// One conversion: `text` replaces the start of the reading and `remainder` is what is left
    /// of it (empty unless the candidate covers only the first clause).
    public struct Conversion {
        public let text: String
        public let remainder: String
        fileprivate let candidate: Candidate
    }

    private let converter = KanaKanjiConverter.withDefaultDictionary()
    private var options: ConvertRequestOptions
    private let neuralModel: URL?
    private let learns: Bool

    public var usesNeuralModel: Bool { neuralModel != nil }

    public init(learningDirectory: URL?, neuralModel: URL?) {
        self.neuralModel = neuralModel
        learns = learningDirectory != nil
        let directory = learningDirectory ?? FileManager.default.temporaryDirectory
        options = ConvertRequestOptions(
            N_best: 10,
            requireJapanesePrediction: .autoMix,
            requireEnglishPrediction: .disabled,
            keyboardLanguage: .ja_JP,
            learningType: learns ? .inputAndOutput : .nothing,
            // Caps the learning file so it cannot grow without bound.
            maxMemoryCount: 8_192,
            memoryDirectoryURL: directory,
            sharedContainerURL: directory,
            textReplacer: .withDefaultEmojiDictionary(),
            specialCandidateProviders: nil,
            // Typo correction is tuned for azooKey's own key layout; ours differs.
            typoCorrectionMode: .disabled,
            metadata: .init(versionString: "kotodute")
        )
    }

    /// Conversion candidates for `reading`, best first. `leftContext` is the text before it.
    public func conversions(for reading: String, leftContext: String?, limit: Int = 30) -> [Conversion] {
        if let neuralModel {
            // As in the azooKey keyboard's default ("medium") setting.
            options.zenzaiMode = .on(
                weight: neuralModel,
                inferenceLimit: 1,
                personalizationMode: nil,
                versionDependentMode: .v3(.init(leftSideContext: leftContext, maxLeftSideContextLength: 20))
            )
        }
        var text = ComposingText()
        text.insertAtCursorPosition(reading, inputStyle: .direct)
        return converter.requestCandidates(text, options: options).mainResults.prefix(limit).map { candidate in
            var rest = text
            rest.prefixComplete(composingCount: candidate.composingCount)
            return Conversion(text: candidate.text, remainder: rest.convertTarget, candidate: candidate)
        }
    }

    /// Records the choice (for learning and for the next conversion's context).
    public func commit(_ conversion: Conversion) {
        let candidate = conversion.candidate
        converter.setCompletedData(candidate)
        if learns, candidate.isLearningTarget {
            converter.updateLearningData(candidate)
            converter.commitUpdateLearningData()
        }
    }

    /// Ends the current composition.
    public func reset() {
        converter.stopComposition()
    }
}
