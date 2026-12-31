import SwiftData
import SwiftUI

/// Words with a fixed translation, and words that are never translated.
struct GlossaryView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \GlossaryTerm.term) private var terms: [GlossaryTerm]
    @Query(sort: \Correction.createdAt, order: .reverse) private var corrections: [Correction]
    @State private var edited: GlossaryTerm?
    @State private var isAdding = false

    var body: some View {
        List {
            Section {
                ForEach(terms) { term in
                    Button { edited = term } label: { row(for: term) }
                }
                .onDelete { offsets in
                    for index in offsets { model.history.context.delete(terms[index]) }
                    saved()
                }
                Button("Add term", systemImage: "plus") { isAdding = true }
            } header: {
                Text("Terms")
            } footer: {
                Text("For example company names, products or family words. The speech recognition also learns these terms.")
            }
            if !corrections.isEmpty {
                Section {
                    ForEach(corrections) { correction in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: correction.source).font(.subheadline).foregroundStyle(.secondary)
                            Text(verbatim: correction.translation)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { model.history.context.delete(corrections[index]) }
                        saved()
                    }
                } header: {
                    Text("Your corrections")
                } footer: {
                    Text("The app uses these translations whenever the same sentence is said again.")
                }
            }
        }
        .navigationTitle("Glossary")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $edited, onDismiss: saved) { GlossaryEditor(term: $0) }
        .sheet(isPresented: $isAdding, onDismiss: saved) { GlossaryEditor(term: nil) }
    }

    private func row(for term: GlossaryTerm) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: term.term).foregroundStyle(.primary)
            Group {
                if term.replacement.trimmed.isEmpty {
                    Text("Is not translated")
                } else {
                    Text(verbatim: "→ " + term.replacement)
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.translation)
        }
    }

    private func saved() {
        model.history.save()
        model.translation.forgetCache()
    }
}

private struct GlossaryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// nil adds a new term.
    let term: GlossaryTerm?

    @State private var word = ""
    @State private var translates = true
    @State private var replacement = ""
    @State private var source = ""
    @State private var target = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Term") {
                    TextField("Word or name", text: $word)
                    languagePicker("Language", selection: $source)
                }
                Section {
                    Toggle("Translate with my wording", isOn: $translates)
                    if translates {
                        TextField("Translation", text: $replacement)
                        languagePicker("Language of the translation", selection: $target)
                    }
                } footer: {
                    Text(translates ? "The app always uses this translation." : "The word stays exactly as it is.")
                }
            }
            .navigationTitle(term == nil ? "New term" : "Edit term")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(word.trimmed.isEmpty || (translates && replacement.trimmed.isEmpty))
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private func languagePicker(_ title: LocalizedStringKey, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("All languages").tag("")
            ForEach(model.languages.all) { Text(verbatim: $0.name).tag($0.id) }
        }
    }

    private func load() {
        guard let term else {
            source = model.session.first.id
            target = model.session.second.id
            return
        }
        word = term.term
        replacement = term.replacement
        translates = !term.replacement.trimmed.isEmpty
        source = term.sourceLanguage
        target = term.targetLanguage
    }

    private func save() {
        let wording = translates ? replacement.trimmed : ""
        let targetLanguage = translates ? target : ""
        if let term {
            term.term = word.trimmed
            term.replacement = wording
            term.sourceLanguage = source
            term.targetLanguage = targetLanguage
        } else {
            model.history.context.insert(GlossaryTerm(
                term: word.trimmed, replacement: wording, sourceLanguage: source, targetLanguage: targetLanguage
            ))
        }
        dismiss()
    }
}
