import Foundation
import SwiftData

/// One session with everything that was said in it.
@Model
final class Conversation {
    @Attribute(.unique) var id: UUID
    var title: String
    var notes: String
    var startedAt: Date
    var updatedAt: Date
    var modeRaw: String
    var firstLanguage: String
    var secondLanguage: String
    /// Names the person gave to "Speaker 1", "Speaker 2" and so on.
    var speakerNames: [String]

    @Relationship(deleteRule: .cascade, inverse: \Utterance.conversation)
    var utterances: [Utterance]

    init(mode: SessionMode, firstLanguage: String, secondLanguage: String) {
        self.id = UUID()
        self.title = ""
        self.notes = ""
        self.startedAt = Date()
        self.updatedAt = Date()
        self.modeRaw = mode.rawValue
        self.firstLanguage = firstLanguage
        self.secondLanguage = secondLanguage
        self.speakerNames = []
        self.utterances = []
    }
}

extension Conversation {
    var mode: SessionMode { SessionMode(rawValue: modeRaw) ?? .conversation }

    var sortedUtterances: [Utterance] { utterances.sorted { $0.createdAt < $1.createdAt } }

    /// The person's title, or the beginning of the first sentence.
    var displayTitle: String {
        let custom = title.trimmed
        if !custom.isEmpty { return custom }
        if let first = utterances.min(by: { $0.createdAt < $1.createdAt })?.originalText, !first.isEmpty {
            return first.count > 48 ? String(first.prefix(48)) + "…" : first
        }
        return String(localized: "New conversation")
    }

    func speakerName(_ index: Int) -> String {
        if speakerNames.indices.contains(index), !speakerNames[index].trimmed.isEmpty { return speakerNames[index] }
        return String(localized: "Speaker \(index + 1)")
    }

    func rename(speaker index: Int, to name: String) {
        var names = speakerNames
        while names.count <= index { names.append("") }
        names[index] = name.trimmed
        speakerNames = names
    }
}

/// One sentence with its translation.
@Model
final class Utterance {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var sourceLanguage: String
    var targetLanguage: String
    var originalText: String
    var translatedText: String
    var engineRaw: String
    var qualityRaw: Int
    /// Confidence of the speech recognition from 0 to 1, when iOS reports one.
    var confidence: Double?
    /// Zero-based speaker number, or nil when unknown.
    var speakerIndex: Int?
    /// Name of the other device in a shared session.
    var author: String?
    var isFavorite: Bool
    /// -1 for a bad translation, 1 for a good one, 0 without feedback.
    var rating: Int
    var translationFailed: Bool
    /// What the recogniser of the other language understood. Lets the person fix a wrong guess with one tap.
    var otherText: String?
    var conversation: Conversation?

    init(originalText: String, sourceLanguage: String, targetLanguage: String, createdAt: Date = Date()) {
        self.id = UUID()
        self.createdAt = createdAt
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.originalText = originalText
        self.translatedText = ""
        self.engineRaw = TranslationEngineKind.none.rawValue
        self.qualityRaw = TranslationQuality.unknown.rawValue
        self.confidence = nil
        self.speakerIndex = nil
        self.author = nil
        self.isFavorite = false
        self.rating = 0
        self.translationFailed = false
        self.otherText = nil
    }
}

extension Utterance {
    var engine: TranslationEngineKind {
        get { TranslationEngineKind(rawValue: engineRaw) ?? .none }
        set { engineRaw = newValue.rawValue }
    }

    var quality: TranslationQuality {
        get { TranslationQuality(rawValue: qualityRaw) ?? .unknown }
        set { qualityRaw = newValue.rawValue }
    }

    func apply(_ output: TranslationOutput) {
        translatedText = output.text
        engine = output.engine
        quality = output.quality
        translationFailed = false
    }
}

/// A word or name with a fixed translation, or one that must stay as it is.
@Model
final class GlossaryTerm {
    @Attribute(.unique) var id: UUID
    var term: String
    /// Empty means: do not translate.
    var replacement: String
    /// Language codes, or empty for every language.
    var sourceLanguage: String
    var targetLanguage: String
    var createdAt: Date

    init(term: String, replacement: String, sourceLanguage: String, targetLanguage: String) {
        self.id = UUID()
        self.term = term
        self.replacement = replacement
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.createdAt = Date()
    }
}

/// A phrase the person saved for quick use.
@Model
final class SavedPhrase {
    @Attribute(.unique) var id: UUID
    var text: String
    var translation: String
    var sourceLanguage: String
    var targetLanguage: String
    var createdAt: Date
    var useCount: Int

    init(text: String, translation: String, sourceLanguage: String, targetLanguage: String) {
        self.id = UUID()
        self.text = text
        self.translation = translation
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.createdAt = Date()
        self.useCount = 0
    }
}

/// A translation the person corrected. The same sentence uses the correction from then on.
@Model
final class Correction {
    @Attribute(.unique) var id: UUID
    var source: String
    var translation: String
    var sourceLanguage: String
    var targetLanguage: String
    var createdAt: Date

    init(source: String, translation: String, sourceLanguage: String, targetLanguage: String) {
        self.id = UUID()
        self.source = source
        self.translation = translation
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.createdAt = Date()
    }
}
