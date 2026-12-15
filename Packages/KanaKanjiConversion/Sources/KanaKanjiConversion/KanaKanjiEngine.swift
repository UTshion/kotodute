import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import os

/// Kana-kanji conversion of the composing reading, backed by azooKey's converter and dictionary.
///
/// With a zenz model (`neuralModel`), candidates are re-ranked by the neural engine Zenzai, which
/// also reads the text before the cursor; without one, the dictionary alone converts.
/// The dictionary is read on demand, so creating the engine is cheap until the first request.
/// Learning (preferring candidates chosen before) is only used when a directory is given.
///
/// Conversion comes in two passes (`Pass`). The dictionary pass reuses the previous reading's
/// lattice and only adds what the new characters change, so it keeps up with fast typing. The
/// neural pass rebuilds everything and runs Zenzai on every call (azooKey has no incremental
/// Zenzai yet), so it is meant to run once typing pauses. Each pass has its own converter
/// session, as the Zenzai path leaves the session's lattice cache stale for the dictionary path;
/// both share one dictionary.
///
/// Conversion (dictionary lookups, Zenzai inference, learning-file writes) is slow enough to drop
/// key presses if it ran on the main thread, so the converter lives on its own serial queue.
/// Every call is safe from any thread and runs in call order; a request that is overtaken by a
/// newer one of the same pass before it starts is skipped, so fast typing doesn't queue up work.
public final class KanaKanjiEngine: @unchecked Sendable {
    /// One conversion: `text` replaces the start of the reading and `remainder` is what is left
    /// of it (empty unless the candidate covers only the first clause).
    public struct Conversion: Sendable {
        public let text: String
        public let remainder: String
        fileprivate let candidate: Candidate
    }

    public enum Pass: Sendable {
        /// Dictionary only, incremental: fast enough for every key press.
        case dictionary
        /// Zenzai's re-ranking when a model is installed (otherwise the same as `dictionary`).
        case neural
    }

    // Only touched on `queue`.
    private let converter = KanaKanjiConverter.withDefaultDictionary()
    private var options: ConvertRequestOptions
    private lazy var dictionarySession = converter.createSession()

    /// Below the UI's priority: Zenzai's inference threads (created from this queue, so they
    /// inherit its QoS) would otherwise compete with the main thread and the host app on the
    /// performance cores and make typing lag. `conversionsNow` waits on it synchronously, which
    /// raises the work to the caller's priority for that call.
    private let queue = DispatchQueue(label: "kotodute.kana-kanji", qos: .utility)
    /// Number of the newest request of each pass; older ones that haven't started are skipped.
    private let latestRequests = OSAllocatedUnfairLock(initialState: (dictionary: 0, neural: 0))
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

    /// Conversion candidates for `reading`, best first, computed off the main thread.
    /// `leftContext` is the text before the reading (read by Zenzai). Returns `nil` when a newer
    /// request of the same pass (or `conversionsNow`) made this one obsolete before it ran.
    public func conversions(for reading: String, leftContext: String?, pass: Pass,
                            limit: Int = 60) async -> [Conversion]? {
        let usesNeural = pass == .neural && usesNeuralModel
        let request = latestRequests.withLock { latest in
            if usesNeural {
                latest.neural += 1
                return latest.neural
            }
            latest.dictionary += 1
            return latest.dictionary
        }
        return await withCheckedContinuation { continuation in
            queue.async {
                let latest = self.latestRequests.withLock { usesNeural ? $0.neural : $0.dictionary }
                guard latest == request else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: self.convert(reading, leftContext: leftContext,
                                                            neural: usesNeural, limit: limit))
            }
        }
    }

    /// The best candidates for `reading` (the neural pass when available), waiting for them.
    /// For when the user needs them right away (次候補); pending requests are dropped.
    public func conversionsNow(for reading: String, leftContext: String?, limit: Int = 60) -> [Conversion] {
        dropPendingRequests()
        return queue.sync { convert(reading, leftContext: leftContext, neural: usesNeuralModel, limit: limit) }
    }

    /// Records the choice (for learning and for the next conversion's context).
    public func commit(_ conversion: Conversion) {
        let candidate = conversion.candidate
        queue.async {
            // Both sessions continue from the confirmed clause.
            self.converter.setCompletedData(candidate)
            try? self.converter.withSession(self.dictionarySession) {
                self.converter.setCompletedData(candidate)
            }
            if self.learns, candidate.isLearningTarget {
                self.converter.updateLearningData(candidate)
                self.converter.commitUpdateLearningData()
            }
        }
    }

    /// Ends the current composition. Requests not yet started are dropped.
    public func reset() {
        dropPendingRequests()
        queue.async {
            self.converter.stopComposition()
            try? self.converter.withSession(self.dictionarySession) {
                self.converter.stopComposition()
            }
        }
    }

    private func dropPendingRequests() {
        latestRequests.withLock { latest in
            latest.dictionary += 1
            latest.neural += 1
        }
    }

    // MARK: On the queue

    private func convert(_ reading: String, leftContext: String?, neural: Bool, limit: Int) -> [Conversion] {
        dispatchPrecondition(condition: .onQueue(queue))
        var text = ComposingText()
        text.insertAtCursorPosition(reading, inputStyle: .direct)
        let candidates: [Candidate]
        if neural, let neuralModel {
            // As in the azooKey keyboard's default ("medium") setting.
            options.zenzaiMode = .on(
                weight: neuralModel,
                inferenceLimit: 1,
                personalizationMode: nil,
                versionDependentMode: .v3(.init(leftSideContext: leftContext, maxLeftSideContextLength: 20))
            )
            candidates = converter.requestCandidates(text, options: options).mainResults
        } else {
            options.zenzaiMode = .off
            let session = usesNeuralModel ? dictionarySession : nil
            if let session {
                candidates = (try? converter.withSession(session) {
                    converter.requestCandidates(text, options: options).mainResults
                }) ?? []
            } else {
                candidates = converter.requestCandidates(text, options: options).mainResults
            }
        }
        // Only the head matters for the bar; azooKey can return a thousand or more candidates.
        // Hundreds of candidates share a handful of spans; work each remainder out once.
        var remainders: [(count: ComposingCount, remainder: String)] = []
        let conversions = candidates.prefix(Self.arrangedWindow).map { candidate in
            let remainder: String
            if let known = remainders.first(where: { $0.count == candidate.composingCount }) {
                remainder = known.remainder
            } else {
                var rest = text
                rest.prefixComplete(composingCount: candidate.composingCount)
                remainder = rest.convertTarget
                remainders.append((candidate.composingCount, remainder))
            }
            return Conversion(text: candidate.text, remainder: remainder, candidate: candidate)
        }
        return Array(Self.arrange(conversions, reading: reading).prefix(limit))
    }

    // MARK: Ordering

    private static let arrangedWindow = 400
    private static let leadingCount = 5
    private static let leadingPredictionLimit = 2
    private static let perLengthLimit = 4
    /// How far below the best a candidate's score may be to count as common. Scores are
    /// log-probability-like and only comparable for the same span of the reading (shorter words
    /// score higher), so partial conversions are compared within one length. Measured on
    /// azooKey's default dictionary: for かんこう… 刊行 −9, 観光 −9, 敢行 −11, 桓公 −12, 菅公 −14.
    private static let sentenceMargin: Float = 8
    private static let partialMargin: Float = 4
    /// Partial conversions scoring below this are rare or odd whatever the length (向背 −19,
    /// 私は楽 −24), while common ones stay above it (観光地 −11, 私は −12, 今日は −15).
    private static let partialFloor: Float = -16
    /// A prediction that only adds one of these to the reading (こんにちはー, ありがとう〜) is noise.
    private static let trivialPredictionEndings: Set<Character> = ["ー", "〜", "~", "ァ", "ィ", "ゥ", "ェ", "ォ", "ア", "イ", "ウ", "エ", "オ"]
    /// Small kana and ー can't start a reading: a split before them cuts a syllable (き|ょう).
    private static let unsplittable: Set<Character> = ["ぁ", "ぃ", "ぅ", "ぇ", "ぉ", "ゃ", "ゅ", "ょ", "ゎ", "ー"]

    /// Reorders azooKey's list for a scrolling candidate bar, closer to the system keyboard's.
    ///
    /// azooKey lists the whole-reading conversions, a few first-clause conversions, and then
    /// every dictionary word at the start of the reading, longest first. With a long reading
    /// the short words (to convert just the start) end up far behind rare long ones. Here:
    /// 1. whole-reading conversions close to the best, an exact one first and at most two
    ///    predictions;
    /// 2. the reading in hiragana and katakana;
    /// 3. common partial conversions (multi-word clauses and single words scoring close to the
    ///    best of their kind), longest coverage first, a few per length;
    /// 4. everything else in azooKey's order, except splits inside a syllable, which are dropped.
    static func arrange(_ conversions: [Conversion], reading: String) -> [Conversion] {
        let readingCount = reading.count
        var used = Set<Int>()
        var result: [Conversion] = []
        func take(_ index: Int) {
            guard used.insert(index).inserted else { return }
            result.append(conversions[index])
        }
        func score(_ index: Int) -> Float { Float(conversions[index].candidate.value) }
        func isPrediction(_ index: Int) -> Bool { conversions[index].candidate.rubyCount > readingCount }
        func isTrivialPrediction(_ index: Int) -> Bool {
            let candidate = conversions[index].candidate
            guard candidate.rubyCount == readingCount + 1 else { return false }
            let ruby = candidate.data.map(\.ruby).joined()
            return ruby.last.map(trivialPredictionEndings.contains) ?? false
                || candidate.text.last.map(trivialPredictionEndings.contains) ?? false
        }

        let whole = conversions.indices.filter { conversions[$0].remainder.isEmpty }
        let partial = conversions.indices.filter { index in
            guard let first = conversions[index].remainder.first else { return false }
            return !unsplittable.contains(first)
        }

        // 1. Leading whole-reading conversions.
        let leading = whole.prefix(leadingCount * 2)
        if let best = leading.first(where: { !isPrediction($0) }) {
            take(best)
            var predictions = 0
            for index in leading where result.count < leadingCount && score(index) >= score(best) - sentenceMargin {
                if isPrediction(index) {
                    guard predictions < leadingPredictionLimit, !isTrivialPrediction(index) else { continue }
                    predictions += 1
                }
                take(index)
            }
        }

        // 2. The reading as kana, as azooKey offers it.
        let kana: Set<String> = [reading, katakana(reading)]
        for index in whole where kana.contains(conversions[index].text) {
            take(index)
        }

        // 3. Common partial conversions by coverage, a few per length.
        var byLength: [Int: [Int]] = [:]
        for index in partial where score(index) >= partialFloor {
            byLength[readingCount - conversions[index].remainder.count, default: []].append(index)
        }
        for length in byLength.keys.sorted(by: >) {
            guard let group = byLength[length], let best = group.map(score).max() else { continue }
            group.filter { score($0) >= best - partialMargin }.prefix(perLengthLimit).forEach(take)
        }

        // 4. The rest as azooKey ordered it.
        whole.forEach(take)
        partial.forEach(take)
        return result
    }

    /// Hiragana to katakana by shifting the scalars (ぁ U+3041…ゖ U+3096 → ァ U+30A1…).
    private static func katakana(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if (0x3041...0x3096).contains(scalar.value), let shifted = Unicode.Scalar(scalar.value + 0x60) {
                scalars.append(shifted)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}
