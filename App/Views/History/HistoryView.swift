import SwiftData
import SwiftUI

/// All saved conversations with search and favourites. Can be locked with Face ID.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if model.settings.prefs.locksHistory, !model.lock.isUnlocked {
                    LockedView()
                } else {
                    ConversationList()
                }
            }
            .navigationTitle("History")
        }
        .overlay {
            // iOS takes a picture for the app switcher when the app becomes inactive.
            if model.settings.prefs.locksHistory, scenePhase != .active {
                Color(uiColor: .systemBackground)
                    .ignoresSafeArea()
                    .overlay { Image(systemName: "lock").font(.largeTitle).foregroundStyle(.secondary) }
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct LockedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("History is locked", systemImage: "lock")
        } description: {
            Text("Your conversations are protected.")
        } actions: {
            Button {
                Task { await model.lock.unlock() }
            } label: {
                Label("Unlock", systemImage: AppLock.method.symbol)
            }
            .buttonStyle(.borderedProminent)
        }
        .task { await model.lock.unlock() }
    }
}

private struct ConversationList: View {
    enum Filter: Hashable {
        case all, favorites
    }

    @Environment(AppModel.self) private var model
    @Query(sort: \Conversation.updatedAt, order: .reverse) private var conversations: [Conversation]
    @State private var search = ""
    @State private var filter = Filter.all
    @State private var selected: Utterance?

    var body: some View {
        List {
            Picker("Show", selection: $filter) {
                Text("Conversations").tag(Filter.all)
                Text("Favorites").tag(Filter.favorites)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            switch filter {
            case .all: conversationRows
            case .favorites: FavoriteSentences(search: search, selected: $selected)
            }
        }
        .searchable(text: $search, prompt: Text("Search in all sentences"))
        .overlay {
            if conversations.isEmpty {
                ContentUnavailableView(
                    "No conversations yet", systemImage: "clock.arrow.circlepath",
                    description: Text("Everything you translate is saved here, only on this device.")
                )
            } else if filter == .all, results.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .navigationDestination(for: Conversation.self) { ConversationView(conversation: $0) }
        .sheet(item: $selected) { UtteranceDetailView(utterance: $0) }
    }

    private var results: [Conversation] {
        let query = search.trimmed
        guard !query.isEmpty else { return conversations }
        return conversations.filter { conversation in
            conversation.title.localizedStandardContains(query)
                || conversation.notes.localizedStandardContains(query)
                || conversation.utterances.contains {
                    $0.originalText.localizedStandardContains(query) || $0.translatedText.localizedStandardContains(query)
                }
        }
    }

    private var conversationRows: some View {
        ForEach(results) { conversation in
            NavigationLink(value: conversation) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: conversation.displayTitle).font(.headline).lineLimit(2)
                    HStack(spacing: 6) {
                        Image(systemName: conversation.mode.symbol).accessibilityLabel(Text(verbatim: conversation.mode.title))
                        Text(conversation.startedAt, format: .dateTime.day().month().year().hour().minute())
                        Text(verbatim: "·")
                        Text("Sentences: \(conversation.utterances.count)")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if let match = firstMatch(in: conversation) {
                        Text(verbatim: match).font(.footnote).foregroundStyle(Theme.translation).lineLimit(2)
                    }
                }
            }
        }
        .onDelete { offsets in
            for index in offsets { delete(results[index]) }
        }
    }

    /// Shows where the search text was found.
    private func firstMatch(in conversation: Conversation) -> String? {
        let query = search.trimmed
        guard !query.isEmpty else { return nil }
        for utterance in conversation.sortedUtterances {
            if utterance.originalText.localizedStandardContains(query) { return utterance.originalText }
            if utterance.translatedText.localizedStandardContains(query) { return utterance.translatedText }
        }
        return nil
    }

    private func delete(_ conversation: Conversation) {
        if conversation.id == model.session.conversation?.id {
            model.session.stop()
            model.session.startNewConversation()
        }
        model.history.delete(conversation)
    }
}

/// Favourite sentences from all conversations.
private struct FavoriteSentences: View {
    @Environment(AppModel.self) private var model
    @Query(
        filter: #Predicate<Utterance> { $0.isFavorite },
        sort: \Utterance.createdAt, order: .reverse
    ) private var favorites: [Utterance]
    let search: String
    @Binding var selected: Utterance?

    var body: some View {
        let query = search.trimmed
        let shown = query.isEmpty ? favorites : favorites.filter {
            $0.originalText.localizedStandardContains(query) || $0.translatedText.localizedStandardContains(query)
        }
        if shown.isEmpty {
            Text("Tap the star of a sentence to find it here again.").foregroundStyle(.secondary)
        }
        ForEach(shown) { utterance in
            Button { selected = utterance } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: utterance.originalText).foregroundStyle(.primary)
                    Text(verbatim: utterance.translatedText).font(.subheadline).foregroundStyle(Theme.translation)
                }
            }
            .swipeActions {
                Button("Remove from favorites", systemImage: "star.slash") { model.session.toggleFavorite(utterance) }
            }
        }
    }
}
