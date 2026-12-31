import SwiftData
import SwiftUI
import UIKit

/// Everything that can be done with one sentence.
struct UtteranceDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let utterance: Utterance

    @State private var alternatives: [TranslationAlternative] = []
    @State private var isSearching = false
    @State private var backTranslation: String?
    @State private var backTranslationFailed = false
    @State private var editing: EditedPart?
    @State private var sharedImage: SharedFile?

    enum EditedPart: Identifiable {
        case original, translation
        var id: Self { self }
    }

    private var session: LiveSession { model.session }
    private var source: Language { model.languages.language(utterance.sourceLanguage) }
    private var target: Language { model.languages.language(utterance.targetLanguage) }

    var body: some View {
        NavigationStack {
            List {
                originalSection
                translationSection
                if !utterance.translatedText.isEmpty {
                    checkSection
                    alternativesSection
                    feedbackSection
                }
                moreSection
            }
            .navigationTitle("Sentence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $editing) { part in
                EditTextView(
                    title: part == .original ? "Edit original" : "Correct translation",
                    text: part == .original ? utterance.originalText : utterance.translatedText
                ) { text in
                    if part == .original {
                        session.editOriginal(of: utterance, to: text)
                    } else {
                        session.correct(utterance, to: text)
                    }
                    alternatives = []
                    backTranslation = nil
                }
            }
            .sheet(item: $sharedImage) { file in ActivityView(items: [file.url]) }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Text

    private var originalSection: some View {
        Section {
            TextWithReading(text: utterance.originalText, language: source, reader: target, color: Theme.original)
            HStack {
                SpeakButton(text: utterance.originalText, language: source)
                Spacer()
                Button("Edit", systemImage: "pencil") { editing = .original }
            }
            .buttonStyle(.borderless)
            if let other = utterance.otherText, !other.isEmpty {
                Button {
                    session.switchLanguage(of: utterance)
                    alternatives = []
                    backTranslation = nil
                } label: {
                    Label {
                        Text("This was \(target.name)")
                        Text(verbatim: other).font(.footnote).foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
            }
        } header: {
            Text(verbatim: source.name)
        }
    }

    private var translationSection: some View {
        Section {
            if utterance.translationFailed || utterance.translatedText.isEmpty {
                Text("Not translated yet").foregroundStyle(.secondary)
                Button("Translate again", systemImage: "arrow.clockwise") { session.retranslate(utterance) }
                Button("Show language packs", systemImage: "arrow.down.circle") {
                    dismiss()
                    model.showsLanguagePacks = true
                }
            } else {
                TextWithReading(text: utterance.translatedText, language: target, reader: source, color: Theme.translation)
                HStack {
                    SpeakButton(text: utterance.translatedText, language: target)
                    Spacer()
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = utterance.translatedText }
                    Spacer()
                    Button("Correct", systemImage: "pencil") { editing = .translation }
                }
                .buttonStyle(.borderless)
                Label {
                    Text(verbatim: utterance.engine.title)
                    Text(verbatim: utterance.quality.title).font(.footnote).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: utterance.engine.symbol)
                }
                .font(.subheadline)
            }
        } header: {
            Text(verbatim: target.name)
        }
    }

    // MARK: Checking

    private var checkSection: some View {
        Section {
            if let backTranslation {
                Text(verbatim: backTranslation).textDirection(of: source).textSelection(.enabled)
            } else if backTranslationFailed {
                Text("The sentence could not be translated back.").foregroundStyle(.secondary)
            } else {
                Button("Translate back", systemImage: "arrow.uturn.backward") {
                    Task { await translateBack() }
                }
            }
        } header: {
            Text("Check")
        } footer: {
            Text("Translating back shows whether the meaning survived, even if you cannot read \(target.name).")
        }
    }

    private var alternativesSection: some View {
        Section("Other ways to say it") {
            if isSearching {
                ProgressView().frame(maxWidth: .infinity)
            } else if alternatives.isEmpty {
                Button("Suggest alternatives", systemImage: "sparkles") {
                    Task { await findAlternatives() }
                }
            }
            ForEach(alternatives) { alternative in
                Button {
                    session.correct(utterance, to: alternative.text)
                    alternatives.removeAll { $0.id == alternative.id }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: alternative.text).foregroundStyle(.primary).textDirection(of: target)
                        Text(verbatim: alternative.label).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityHint(Text("Uses this translation from now on."))
            }
        }
    }

    private var feedbackSection: some View {
        Section {
            HStack {
                Text("Was this translation good?")
                Spacer()
                rateButton(1, symbol: "hand.thumbsup", label: "Good translation")
                rateButton(-1, symbol: "hand.thumbsdown", label: "Bad translation")
            }
            if utterance.rating < 0 {
                Button("Enter a better translation", systemImage: "pencil") { editing = .translation }
            }
        } footer: {
            Text("Feedback stays on this device. Corrections are used for the same sentence next time.")
        }
    }

    private func rateButton(_ value: Int, symbol: String, label: LocalizedStringKey) -> some View {
        Button { session.rate(utterance, value) } label: {
            Image(systemName: utterance.rating == value ? symbol + ".fill" : symbol)
                .font(.title3)
                .frame(width: 44, height: 36)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(utterance.rating == value ? .isSelected : [])
    }

    // MARK: More

    private var moreSection: some View {
        Section {
            Button(utterance.isFavorite ? "Remove from favorites" : "Mark as favorite",
                   systemImage: utterance.isFavorite ? "star.slash" : "star") {
                session.toggleFavorite(utterance)
            }
            Button("Save as phrase", systemImage: "text.badge.plus") { saveAsPhrase() }
                .disabled(utterance.translatedText.isEmpty)
            if let conversation = utterance.conversation, model.settings.prefs.labelSpeakers, utterance.author == nil {
                Menu("Speaker", systemImage: "person.wave.2") {
                    ForEach(0..<6, id: \.self) { index in
                        Button { session.assign(utterance, toSpeaker: index) } label: {
                            if utterance.speakerIndex == index {
                                Label(conversation.speakerName(index), systemImage: "checkmark")
                            } else {
                                Text(verbatim: conversation.speakerName(index))
                            }
                        }
                    }
                }
            }
            ShareLink(item: shareText) { Label("Share as text", systemImage: "square.and.arrow.up") }
            Button("Share as picture", systemImage: "photo") {
                let card = ShareCard(
                    original: utterance.originalText, translation: utterance.translatedText, source: source, target: target
                )
                if let url = card.pngFile() { sharedImage = SharedFile(url: url) }
            }
            .disabled(utterance.translatedText.isEmpty)
            Button("Delete sentence", systemImage: "trash", role: .destructive) {
                dismiss()
                session.delete(utterance)
            }
        }
    }

    private var shareText: String {
        utterance.translatedText.isEmpty ? utterance.originalText : "\(utterance.originalText)\n\n\(utterance.translatedText)"
    }

    private func saveAsPhrase() {
        model.history.context.insert(SavedPhrase(
            text: utterance.originalText, translation: utterance.translatedText,
            sourceLanguage: utterance.sourceLanguage, targetLanguage: utterance.targetLanguage
        ))
        model.history.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }

    private func translateBack() async {
        do {
            backTranslation = try await model.translation.backTranslation(of: utterance.translatedText, from: target, to: source)
        } catch {
            backTranslationFailed = true
        }
    }

    private func findAlternatives() async {
        isSearching = true
        alternatives = await model.translation.alternatives(
            for: utterance.originalText, current: utterance.translatedText, from: source, to: target
        )
        isSearching = false
    }
}

/// Text with help for the pronunciation below.
struct TextWithReading: View {
    let text: String
    let language: Language
    let reader: Language
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: text)
                .font(.title2.weight(.semibold))
                .foregroundStyle(color)
                .textDirection(of: language)
                .textSelection(.enabled)
            if let reading = Phonetics.reading(of: text, in: language, for: reader) {
                Text(verbatim: reading)
                    .font(.body)
                    .italic()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Pronunciation: \(reading)"))
            }
        }
        .padding(.vertical, 4)
    }
}

struct SpeakButton: View {
    @Environment(AppModel.self) private var model
    @State private var id = UUID()
    let text: String
    let language: Language

    var body: some View {
        let isSpeaking = model.voice.isSpeaking && model.voice.speakingID == id
        Button(isSpeaking ? "Stop" : "Speak", systemImage: isSpeaking ? "stop.fill" : "speaker.wave.2") {
            model.voice.toggle(text, in: language, id: id)
        }
    }
}

/// A small editor for one text.
struct EditTextView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool
    let title: LocalizedStringKey
    @State var text: String
    let onSave: (String) -> Void

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.title3)
                .focused($isFocused)
                .padding(.horizontal)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            onSave(text)
                            dismiss()
                        }
                        .disabled(text.trimmed.isEmpty)
                    }
                }
                .onAppear { isFocused = true }
        }
        .presentationDetents([.medium])
    }
}
