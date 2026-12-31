import Foundation
import Observation

/// Who produced a translation.
enum TranslationEngineKind: String, Codable {
    case none
    case onDevice
    /// Two on-device translations with English in between.
    case pivot
    case cloud
    case phrasebook
    /// A translation the person corrected earlier.
    case memory

    var title: String {
        switch self {
        case .none: String(localized: "Not translated")
        case .onDevice: String(localized: "On this device")
        case .pivot: String(localized: "On this device, via English")
        case .cloud: String(localized: "Cloud (DeepL)")
        case .phrasebook: String(localized: "Built-in phrasebook")
        case .memory: String(localized: "Your correction")
        }
    }

    var symbol: String {
        switch self {
        case .none: "minus.circle"
        case .onDevice, .pivot: "iphone"
        case .cloud: "cloud"
        case .phrasebook: "book.closed"
        case .memory: "checkmark.seal"
        }
    }
}

/// A careful estimate, shown as one to three bars.
enum TranslationQuality: Int, Codable {
    case unknown, basic, good, high

    var title: String {
        switch self {
        case .unknown: String(localized: "Unknown quality")
        case .basic: String(localized: "Basic quality, please double-check")
        case .good: String(localized: "Good quality")
        case .high: String(localized: "High quality")
        }
    }
}

struct TranslationOutput: Equatable {
    var text: String
    var engine: TranslationEngineKind
    var quality: TranslationQuality
}

struct TranslationAlternative: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let label: String
}

/// Translates text and applies everything around it: corrections, glossary, names and politeness.
///
/// Order of the engines: earlier corrections, then the cloud (only if allowed and online),
/// then the device, then the built-in phrasebook.
@MainActor
@Observable
final class TranslationService {
    enum Purpose {
        /// A sentence that is still being spoken. Speed matters most and it never leaves the device.
        case live
        case final
    }

    /// Set when the cloud failed and the app continued offline. The status chip shows it.
    private(set) var cloudProblem: String?

    @ObservationIgnored let apple = AppleTranslator()
    @ObservationIgnored private let cloud = CloudTranslator()
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let network: NetworkMonitor
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private var liveCache: [String: String] = [:]

    init(settings: AppSettings, network: NetworkMonitor, history: HistoryStore) {
        self.settings = settings
        self.network = network
        self.history = history
    }

    /// True when finished sentences go to the cloud right now.
    var usesCloud: Bool {
        let prefs = settings.prefs
        return prefs.cloudEnabled && prefs.mode != .travel && network.isOnline && CloudTranslator.isConfigured
    }

    // MARK: Translate

    func translate(
        _ text: String, from source: Language, to target: Language,
        purpose: Purpose = .final, formality: Formality? = nil, confidence: Double? = nil
    ) async throws -> TranslationOutput {
        let input = text.trimmed
        guard !input.isEmpty else { return TranslationOutput(text: "", engine: .none, quality: .unknown) }
        guard source.id != target.id else { return TranslationOutput(text: input, engine: .none, quality: .unknown) }

        if purpose == .final, let corrected = history.correction(for: input, from: source, to: target) {
            return TranslationOutput(text: corrected, engine: .memory, quality: .high)
        }

        let style = formality ?? settings.prefs.formality
        if purpose == .final, usesCloud {
            do {
                let result = try await throughCloud(input, from: source, to: target, style: style)
                cloudProblem = nil
                return result
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Never leave the person without a translation: continue on the device.
                cloudProblem = error.localizedDescription
            }
        }

        do {
            var output = try await onDevice(input, from: source, to: target, purpose: purpose)
            if style != .automatic {
                output.text = FormalityAdjuster.adjust(
                    output.text, language: target, to: style, source: input, sourceLanguage: source
                )
            }
            if let confidence, confidence < 0.45, output.quality == .good || output.quality == .high {
                output.quality = .basic         // The words themselves are uncertain.
            }
            return output
        } catch {
            if let phrase = Phrasebook.shared.translate(input, from: source, to: target) {
                return TranslationOutput(text: phrase, engine: .phrasebook, quality: .high)
            }
            throw error
        }
    }

    /// Translates a sentence that is still being spoken. Finished parts come from a cache.
    func liveTranslation(of text: String, from source: Language, to target: Language) async -> String? {
        if liveCache.count > 300 { liveCache.removeAll() }
        var parts: [String] = []
        for sentence in TextCleaner.sentences(in: text, language: source, joinsShortOnes: false) {
            let key = "\(source.id)>\(target.id)|\(sentence)"
            if let known = liveCache[key] {
                parts.append(known)
                continue
            }
            guard let output = try? await translate(sentence, from: source, to: target, purpose: .live) else { return nil }
            liveCache[key] = output.text
            parts.append(output.text)
        }
        return parts.joined(separator: target.usesSpaces ? " " : "")
    }

    /// Call this after the glossary or the politeness setting changed.
    func forgetCache() {
        liveCache.removeAll()
    }

    /// Other ways to say the same.
    func alternatives(for text: String, current: String, from source: Language, to target: Language) async -> [TranslationAlternative] {
        var found: [TranslationAlternative] = []

        func add(_ candidate: String?, _ label: String) {
            guard let candidate = candidate?.trimmed, !candidate.isEmpty else { return }
            let key = candidate.normalizedForComparison
            guard key != current.normalizedForComparison,
                  !found.contains(where: { $0.text.normalizedForComparison == key }) else { return }
            found.append(TranslationAlternative(text: candidate, label: label))
        }

        if FormalityAdjuster.supports(target) {
            for (style, label) in [(Formality.formal, String(localized: "Formal")), (Formality.informal, String(localized: "Informal"))] {
                add(FormalityAdjuster.adjust(current, language: target, to: style, source: text, sourceLanguage: source), label)
            }
        }
        let plain = [TextSegment(text: text)]
        let precise = try? await apple.translate(plain, from: source, to: target, fidelity: .precise)
        add(precise, String(localized: "Other wording"))
        let fast = try? await apple.translate(plain, from: source, to: target, fidelity: .fast)
        add(fast, String(localized: "Other wording"))
        let detour = try? await viaEnglish(text, from: source, to: target)
        add(detour, String(localized: "Via English"))
        if usesCloud {
            let online = try? await throughCloud(text, from: source, to: target, style: settings.prefs.formality)
            add(online?.text, String(localized: "Cloud (DeepL)"))
        }
        return found
    }

    /// Translates a translation back, so that people can check a language they cannot read.
    func backTranslation(of text: String, from target: Language, to source: Language) async throws -> String {
        try await apple.translate([TextSegment(text: text)], from: target, to: source, fidelity: .precise)
    }

    // MARK: On the device

    private func onDevice(
        _ text: String, from source: Language, to target: Language, purpose: Purpose
    ) async throws -> TranslationOutput {
        let isPrecise = purpose == .final && settings.prefs.priority != .fast
        let fidelity: AppleTranslator.Fidelity = isPrecise ? .precise : .fast
        let rules = history.glossaryRules(from: source, to: target)

        do {
            let result = try await applyGlossary(rules, to: text, from: source, to: target, fidelity: fidelity)
            var translation = result.translation
            if purpose == .final, settings.prefs.protectsNames {
                translation = await keepNames(in: translation, original: text, rules: rules, from: source, to: target, fidelity: fidelity)
            }
            let quality: TranslationQuality = result.missed ? .basic : (isPrecise ? .high : .good)
            return TranslationOutput(text: translation, engine: .onDevice, quality: quality)
        } catch TranslationFailure.unsupportedPair {
            let detour = try await viaEnglish(text, from: source, to: target)
            return TranslationOutput(text: detour, engine: .pivot, quality: .basic)
        }
    }

    /// Translates with glossary terms. `missed` is true if a term could not be enforced.
    private func applyGlossary(
        _ rules: [GlossaryRule], to text: String, from source: Language, to target: Language,
        fidelity: AppleTranslator.Fidelity
    ) async throws -> (translation: String, missed: Bool) {
        let (segments, used) = GlossaryMatcher.segments(of: text, applying: rules, language: source)
        let translation = try await apple.translate(segments, from: source, to: target, fidelity: fidelity)
        guard !used.isEmpty, !AppleTranslator.supportsProtectedText else { return (translation, false) }

        // Before iOS 26.4 the framework cannot protect words, so check the result.
        let lost = used.filter { !GlossaryMatcher.contains($0.output, in: translation) }
        guard !lost.isEmpty else { return (translation, false) }

        // Translate normally and swap the usual translation of each term for the wanted one.
        var corrected = try await apple.translate([TextSegment(text: text)], from: source, to: target, fidelity: fidelity)
        var missed = false
        for rule in used where !GlossaryMatcher.contains(rule.output, in: corrected) {
            let usual = try await apple.translate([TextSegment(text: rule.term)], from: source, to: target, fidelity: fidelity)
            if let replaced = GlossaryMatcher.replace(usual, with: rule.output, in: corrected) {
                corrected = replaced
            } else {
                missed = true
            }
        }
        return (corrected, missed)
    }

    /// Repeats the translation with protected names if a name was translated like an ordinary word.
    private func keepNames(
        in translation: String, original: String, rules: [GlossaryRule], from source: Language, to target: Language,
        fidelity: AppleTranslator.Fidelity
    ) async -> String {
        let names = NameDetector.personNames(in: original, language: source)
        let lost = names.filter { !NameDetector.survived($0, in: translation, from: source, to: target) }
        guard !lost.isEmpty else { return translation }
        let nameRules = lost.map { GlossaryRule(term: $0, replacement: Phonetics.name($0, from: source, to: target)) }
        guard let second = try? await applyGlossary(nameRules + rules, to: original, from: source, to: target, fidelity: fidelity),
              !second.missed else { return translation }
        return second.translation
    }

    private func viaEnglish(_ text: String, from source: Language, to target: Language) async throws -> String {
        guard source.code != "en", target.code != "en" else { throw TranslationFailure.unsupportedPair(source, target) }
        let english = try await apple.translate([TextSegment(text: text)], from: source, to: .english, fidelity: .precise)
        return try await apple.translate([TextSegment(text: english)], from: .english, to: target, fidelity: .precise)
    }

    // MARK: Cloud

    private func throughCloud(
        _ text: String, from source: Language, to target: Language, style: Formality
    ) async throws -> TranslationOutput {
        var translation = try await cloud.translate(text, from: source, to: target, formality: style)
        let (_, used) = GlossaryMatcher.segments(of: text, applying: history.glossaryRules(from: source, to: target), language: source)
        for rule in used where !GlossaryMatcher.contains(rule.output, in: translation) {
            let usual = try await cloud.translate(rule.term, from: source, to: target, formality: .automatic)
            translation = GlossaryMatcher.replace(usual, with: rule.output, in: translation) ?? translation
        }
        return TranslationOutput(text: translation, engine: .cloud, quality: .high)
    }
}
