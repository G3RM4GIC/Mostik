import SwiftData
import SwiftUI

/// Own phrases and the built-in phrasebook.
struct PhrasesView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SavedPhrase.createdAt, order: .reverse) private var saved: [SavedPhrase]
    @State private var search = ""
    @State private var shown: PhraseItem?
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            PhraseList(saved: saved, search: search, canDelete: true) { shown = $0 }
                .searchable(text: $search)
                .navigationTitle("Phrases")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add phrase", systemImage: "plus") { isAdding = true }
                    }
                }
                .sheet(item: $shown) { PhraseCard(item: $0) }
                .sheet(isPresented: $isAdding) { AddPhraseView() }
        }
    }
}

/// The same list as a sheet: a tap adds the phrase to the conversation.
struct PhrasePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SavedPhrase.useCount, order: .reverse) private var saved: [SavedPhrase]
    @State private var search = ""

    var body: some View {
        NavigationStack {
            PhraseList(saved: saved, search: search, canDelete: false) { item in
                item.saved?.useCount += 1
                model.session.submit(item.text, language: item.source, translation: item.translation)
                dismiss()
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Insert phrase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A phrase in the direction of the current language pair.
struct PhraseItem: Identifiable {
    let id: String
    let text: String
    /// Empty if the phrase has to be translated first.
    let translation: String
    let source: Language
    let target: Language
    var saved: SavedPhrase?
}

private struct PhraseGroup: Identifiable {
    let category: Phrasebook.Category
    let items: [PhraseItem]
    var id: String { category.id }
}

private struct PhraseList: View {
    @Environment(AppModel.self) private var model
    let saved: [SavedPhrase]
    let search: String
    let canDelete: Bool
    let onSelect: (PhraseItem) -> Void

    var body: some View {
        let own = ownItems
        let groups = builtInItems

        List {
            if search.isEmpty || !own.isEmpty {
                Section("My phrases") {
                    if own.isEmpty {
                        Text("Save sentences you use often. They are then one tap away.").foregroundStyle(.secondary)
                    }
                    ForEach(own) { row($0) }
                        .onDelete { offsets in delete(offsets, from: own) }
                        .deleteDisabled(!canDelete)
                }
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { row($0) }
                } header: {
                    Label(Phrasebook.title(for: group.category.id), systemImage: group.category.symbol)
                }
            }
        }
        .overlay {
            if !search.isEmpty, own.isEmpty, groups.isEmpty { ContentUnavailableView.search(text: search) }
        }
    }

    private func row(_ item: PhraseItem) -> some View {
        Button { onSelect(item) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.text).foregroundStyle(.primary).textDirection(of: item.source)
                if !item.translation.isEmpty {
                    Text(verbatim: item.translation)
                        .font(.subheadline)
                        .foregroundStyle(Theme.translation)
                        .textDirection(of: item.target)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func delete(_ offsets: IndexSet, from items: [PhraseItem]) {
        for index in offsets {
            if let phrase = items[index].saved { model.history.context.delete(phrase) }
        }
        model.history.save()
    }

    // MARK: Content

    private func matches(_ texts: String...) -> Bool {
        search.trimmed.isEmpty || texts.contains { $0.localizedStandardContains(search.trimmed) }
    }

    /// Own phrases, shown in the direction of the current languages where possible.
    private var ownItems: [PhraseItem] {
        let first = model.session.first
        return saved
            .filter { matches($0.text, $0.translation) }
            .map { phrase in
                let isReversed = phrase.targetLanguage == first.id
                return PhraseItem(
                    id: phrase.id.uuidString,
                    text: isReversed ? phrase.translation : phrase.text,
                    translation: isReversed ? phrase.text : phrase.translation,
                    source: model.languages.language(isReversed ? phrase.targetLanguage : phrase.sourceLanguage),
                    target: model.languages.language(isReversed ? phrase.sourceLanguage : phrase.targetLanguage),
                    saved: phrase
                )
            }
    }

    /// The built-in phrases exist in German, Russian and English.
    private var builtInItems: [PhraseGroup] {
        let first = model.session.first
        let second = model.session.second
        return Phrasebook.shared.categories.compactMap { category -> PhraseGroup? in
            let items = category.phrases.compactMap { phrase -> PhraseItem? in
                // With another first language the phrases appear in English and are translated live.
                let source = phrase.text[first.code] != nil ? first : Language.english
                guard let text = phrase.text[source.code] else { return nil }
                let translation = phrase.text[second.code] ?? ""
                guard matches(text, translation) else { return nil }
                return PhraseItem(id: phrase.id, text: text, translation: translation, source: source, target: second)
            }
            return items.isEmpty ? nil : PhraseGroup(category: category, items: items)
        }
    }
}

/// One phrase in large letters, with voice and pronunciation.
private struct PhraseCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: PhraseItem
    @State private var translation = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(verbatim: item.text)
                        .font(.title3)
                        .foregroundStyle(Theme.original)
                        .textDirection(of: item.source)
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                    } else if translation.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        TextWithReading(text: translation, language: item.target, reader: item.source, color: Theme.translation)
                        HStack {
                            SpeakButton(text: translation, language: item.target).buttonStyle(.borderedProminent)
                            Button("Show large", systemImage: "arrow.up.left.and.arrow.down.right") {
                                model.session.submit(item.text, language: item.source, translation: translation)
                                dismiss()
                                model.stage = .show
                            }
                            .buttonStyle(.bordered)
                        }
                        .controlSize(.large)
                    }
                }
                .padding(24)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            guard item.translation.isEmpty else {
                translation = item.translation
                return
            }
            do {
                translation = try await model.translation.translate(item.text, from: item.source, to: item.target).text
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

private struct AddPhraseView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var translation = ""
    @State private var isTranslating = false
    @State private var problem: String?

    private var source: Language { model.session.first }
    private var target: Language { model.session.second }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Phrase", text: $text, axis: .vertical)
                } header: {
                    Text(verbatim: source.name)
                }
                Section {
                    TextField("Translation", text: $translation, axis: .vertical)
                    Button("Translate", systemImage: "character.bubble") { Task { await translate() } }
                        .disabled(text.trimmed.isEmpty || isTranslating)
                } header: {
                    Text(verbatim: target.name)
                } footer: {
                    if let problem { Text(verbatim: problem) }
                }
            }
            .navigationTitle("New phrase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(text.trimmed.isEmpty || translation.trimmed.isEmpty)
                }
            }
        }
    }

    private func translate() async {
        isTranslating = true
        problem = nil
        do {
            translation = try await model.translation.translate(text, from: source, to: target).text
        } catch {
            problem = error.localizedDescription
        }
        isTranslating = false
    }

    private func save() {
        model.history.context.insert(SavedPhrase(
            text: text.trimmed, translation: translation.trimmed, sourceLanguage: source.id, targetLanguage: target.id
        ))
        model.history.save()
        dismiss()
    }
}
