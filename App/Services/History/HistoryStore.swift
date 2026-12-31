import Foundation
import SwiftData

/// Stores conversations, phrases, the glossary and corrections in a local database.
/// Nothing is synchronised or uploaded.
@MainActor
final class HistoryStore {
    let container: ModelContainer
    /// Sessions that must not be saved live here and vanish with the app.
    private let temporary: ModelContainer
    /// True if the saved database was damaged and a new one had to be created.
    private(set) var startedOver = false

    private static let schema = Schema([
        Conversation.self, Utterance.self, GlossaryTerm.self, SavedPhrase.self, Correction.self
    ])

    private static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "History", directoryHint: .isDirectory)
    }

    init() {
        let folder = HistoryStore.folder
        let store = folder.appending(path: "history.store")
        do {
            // Encrypted by iOS while the device is locked, but usable by a running session.
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUnlessOpen]
            )
        } catch {
            assertionFailure("Could not create the history folder: \(error)")
        }

        if let container = try? HistoryStore.makeContainer(at: store) {
            self.container = container
        } else {
            // Keep the damaged files for a later rescue and start with an empty database.
            startedOver = true
            let backup = URL.applicationSupportDirectory.appending(path: "History-damaged-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: folder, to: backup)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let container = try? HistoryStore.makeContainer(at: store) {
                self.container = container
            } else {
                self.container = HistoryStore.makeTemporaryContainer()
            }
        }
        temporary = HistoryStore.makeTemporaryContainer()
    }

    private static func makeContainer(at url: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static func makeTemporaryContainer() -> ModelContainer {
        let configuration = ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, groupContainer: .none, cloudKitDatabase: .none
        )
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("The app cannot create a database in memory: \(error)")
        }
    }

    var context: ModelContext { container.mainContext }

    // MARK: Conversations

    func makeConversation(mode: SessionMode, first: Language, second: Language, isSaved: Bool) -> Conversation {
        let conversation = Conversation(mode: mode, firstLanguage: first.id, secondLanguage: second.id)
        let context = isSaved ? container.mainContext : temporary.mainContext
        context.insert(conversation)
        return conversation
    }

    func add(_ utterance: Utterance, to conversation: Conversation) {
        conversation.modelContext?.insert(utterance)
        utterance.conversation = conversation
        conversation.updatedAt = Date()
        save(conversation)
    }

    func delete(_ utterance: Utterance) {
        guard let context = utterance.modelContext else { return }
        context.delete(utterance)
        try? context.save()
    }

    func delete(_ conversation: Conversation) {
        guard let context = conversation.modelContext else { return }
        context.delete(conversation)
        try? context.save()
    }

    func save(_ model: any PersistentModel) {
        try? model.modelContext?.save()
    }

    func save() {
        try? context.save()
    }

    /// Deletes conversations that were not changed for the given number of days.
    func deleteConversations(olderThan days: Int, except current: Conversation?) {
        guard days > 0, let limit = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        let descriptor = FetchDescriptor<Conversation>(predicate: #Predicate<Conversation> { $0.updatedAt < limit })
        for conversation in (try? context.fetch(descriptor)) ?? [] where conversation.id != current?.id {
            context.delete(conversation)
        }
        save()
    }

    func deleteAllConversations() {
        deleteEverything(of: Conversation.self)
        deleteEverything(of: Utterance.self)
        save()
    }

    func deleteAllData() {
        deleteAllConversations()
        deleteEverything(of: GlossaryTerm.self)
        deleteEverything(of: SavedPhrase.self)
        deleteEverything(of: Correction.self)
        save()
    }

    private func deleteEverything<Model: PersistentModel>(of type: Model.Type) {
        for model in (try? context.fetch(FetchDescriptor<Model>())) ?? [] { context.delete(model) }
    }

    // MARK: Glossary

    func glossaryRules(from source: Language, to target: Language) -> [GlossaryRule] {
        let terms = (try? context.fetch(FetchDescriptor<GlossaryTerm>())) ?? []
        return terms.compactMap { term -> GlossaryRule? in
            let matchesSource = term.sourceLanguage.isEmpty || term.sourceLanguage == source.id
            let matchesTarget = term.targetLanguage.isEmpty || term.targetLanguage == target.id
            if matchesSource, matchesTarget {
                return GlossaryRule(term: term.term, replacement: term.replacement.trimmed.isEmpty ? nil : term.replacement)
            }
            // An entry with a translation also works in the other direction.
            if !term.replacement.trimmed.isEmpty, term.sourceLanguage == target.id, term.targetLanguage == source.id {
                return GlossaryRule(term: term.replacement, replacement: term.term)
            }
            return nil
        }
    }

    /// Terms that the speech recognition should know.
    func vocabulary(for language: Language) -> [String] {
        let terms = (try? context.fetch(FetchDescriptor<GlossaryTerm>())) ?? []
        return terms.compactMap { term -> String? in
            if term.sourceLanguage.isEmpty || term.sourceLanguage == language.id { return term.term }
            if term.targetLanguage == language.id, !term.replacement.trimmed.isEmpty { return term.replacement }
            return nil
        }
    }

    // MARK: Corrections

    func correction(for text: String, from source: Language, to target: Language) -> String? {
        let sourceID = source.id
        let targetID = target.id
        let key = text.normalizedForComparison
        let descriptor = FetchDescriptor<Correction>(predicate: #Predicate<Correction> {
            $0.source == key && $0.sourceLanguage == sourceID && $0.targetLanguage == targetID
        })
        return try? context.fetch(descriptor).first?.translation
    }

    /// Remembers a better translation. The original is stored without punctuation, so small differences do not matter.
    func remember(_ translation: String, for text: String, from source: String, to target: String) {
        let key = text.normalizedForComparison
        guard !key.isEmpty, !translation.trimmed.isEmpty else { return }
        let descriptor = FetchDescriptor<Correction>(predicate: #Predicate<Correction> {
            $0.source == key && $0.sourceLanguage == source && $0.targetLanguage == target
        })
        if let known = try? context.fetch(descriptor).first {
            known.translation = translation.trimmed
        } else {
            context.insert(Correction(source: key, translation: translation.trimmed, sourceLanguage: source, targetLanguage: target))
        }
        save()
    }

    // MARK: Backup

    /// By default the history stays out of iCloud and computer backups, so it exists on this device only.
    func setIncludedInBackup(_ isIncluded: Bool) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = !isIncluded
        var folder = Self.folder
        try? folder.setResourceValues(values)
    }
}
