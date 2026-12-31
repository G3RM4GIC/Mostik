import SwiftUI

/// One saved conversation: title, notes, all sentences and export.
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Bindable var conversation: Conversation

    @State private var selected: Utterance?
    @State private var sharedFile: SharedFile?
    @State private var renamedSpeaker: Speaker?
    @State private var speakerName = ""
    @State private var problem: String?
    @State private var asksForDeletion = false
    /// Deleted sentences disappear at once; the database follows a moment later.
    @State private var deleted: Set<UUID> = []

    private struct Speaker: Identifiable {
        let id: Int
    }

    var body: some View {
        List {
            Section {
                TextField("Title", text: $conversation.title, prompt: Text(verbatim: conversation.displayTitle))
                    .font(.headline)
                TextField("Notes", text: $conversation.notes, axis: .vertical)
            }
            if !speakers.isEmpty {
                Section("Speakers") {
                    ForEach(speakers, id: \.self) { index in
                        Button {
                            speakerName = conversation.speakerName(index)
                            renamedSpeaker = Speaker(id: index)
                        } label: {
                            Label {
                                Text(verbatim: conversation.speakerName(index)).foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "person.fill").foregroundStyle(Theme.speaker(index))
                            }
                        }
                        .accessibilityHint(Text("Changes the name."))
                    }
                }
            }
            Section("Sentences") {
                ForEach(sentences) { utterance in
                    Button { selected = utterance } label: {
                        SentenceView(utterance: utterance, kind: conversation.mode.translates ? .both : .original, isLatest: true)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading) {
                        Button("Favorite", systemImage: utterance.isFavorite ? "star.slash" : "star") {
                            model.session.toggleFavorite(utterance)
                        }
                        .tint(.yellow)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            deleted.insert(utterance.id)
                            model.session.delete(utterance)
                        }
                    }
                }
            }
        }
        .navigationTitle(Text(conversation.startedAt, format: .dateTime.day().month().year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarItems }
        .sheet(item: $selected) { UtteranceDetailView(utterance: $0) }
        .sheet(item: $sharedFile) { ActivityView(items: [$0.url]) }
        .alert("Name of the speaker", isPresented: isRenaming, presenting: renamedSpeaker) { speaker in
            TextField("Name", text: $speakerName)
            Button("Save") { conversation.rename(speaker: speaker.id, to: speakerName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Export failed", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: problem ?? "")
        }
        .confirmationDialog("Delete this conversation?", isPresented: $asksForDeletion, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
        }
        .onDisappear { model.history.save() }
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renamedSpeaker != nil }, set: { if !$0 { renamedSpeaker = nil } })
    }

    private var sentences: [Utterance] {
        conversation.sortedUtterances.filter { !deleted.contains($0.id) }
    }

    private var speakers: [Int] {
        Array(Set(conversation.utterances.compactMap(\.speakerIndex))).sorted()
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu("Export", systemImage: "square.and.arrow.up") {
                ForEach(TranscriptExporter.Format.allCases) { format in
                    Button { export(format) } label: { Label(format.title, systemImage: format.symbol) }
                }
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("Continue this conversation", systemImage: "arrow.uturn.forward") {
                model.session.stop()
                model.session.resume(conversation)
                model.selectedTab = .live
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("Delete conversation", systemImage: "trash", role: .destructive) { asksForDeletion = true }
        }
    }

    private func export(_ format: TranscriptExporter.Format) {
        do {
            let url = try TranscriptExporter.file(for: conversation, format: format, languages: model.languages)
            sharedFile = SharedFile(url: url)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func delete() {
        if conversation.id == model.session.conversation?.id {
            model.session.stop()
            model.session.startNewConversation()
        }
        dismiss()
        let history = model.history
        Task {
            // The closing view still reads the conversation for a moment.
            try? await Task.sleep(for: .milliseconds(600))
            history.delete(conversation)
        }
    }
}
