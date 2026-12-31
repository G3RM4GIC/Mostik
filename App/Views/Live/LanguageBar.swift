import SwiftUI

/// The two languages with a button to swap them. A tap on a language offers the favourites,
/// the full list, and the choice to listen for this language only.
struct LanguageBar: View {
    @Environment(AppModel.self) private var model
    @State private var picking: LanguageChoice?

    private var session: LiveSession { model.session }

    var body: some View {
        HStack(spacing: 8) {
            menu(for: .first, language: session.first, color: Theme.original)
            Button {
                withAnimation(.snappy) { model.swapLanguages() }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Swap languages"))
            menu(for: .second, language: session.second, color: Theme.translation)
        }
        .padding(.horizontal, 12)
        .sheet(item: $picking) { side in
            LanguagePicker(side: side)
        }
    }

    private func menu(for side: LanguageChoice, language: Language, color: Color) -> some View {
        Menu {
            Section("Spoken language") {
                Toggle("Detect automatically", isOn: spokenBinding(.automatic))
                Toggle("Only \(language.name)", isOn: spokenBinding(side))
            }
            Section("Favorites") {
                ForEach(favorites(without: language)) { favorite in
                    Button { model.setLanguage(favorite, for: side) } label: { Text(verbatim: favorite.name) }
                }
            }
            Button("All languages…", systemImage: "globe") { picking = side }
        } label: {
            HStack(spacing: 6) {
                if isListening(side) {
                    Image(systemName: "waveform")
                        .symbolEffect(.variableColor.iterative, isActive: session.isHearingSpeech)
                        .accessibilityHidden(true)
                }
                Text(verbatim: language.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(color.opacity(0.12), in: Capsule())
            .overlay { Capsule().strokeBorder(color.opacity(isSelected(side) ? 0.7 : 0), lineWidth: 1.5) }
        }
        .accessibilityLabel(Text(side == .first ? "First language: \(language.name)" : "Second language: \(language.name)"))
    }

    private func favorites(without language: Language) -> [Language] {
        model.settings.prefs.favoriteLanguages
            .filter { $0 != language.id }
            .map { model.languages.language($0) }
    }

    /// True if the person chose this language by hand.
    private func isSelected(_ side: LanguageChoice) -> Bool {
        (session.isActive ? session.activeSide : model.settings.prefs.spokenLanguage) == side
    }

    private func isListening(_ side: LanguageChoice) -> Bool {
        session.phase == .listening && (session.activeSide == .automatic || session.activeSide == side)
    }

    private func spokenBinding(_ choice: LanguageChoice) -> Binding<Bool> {
        Binding(
            get: { model.settings.prefs.spokenLanguage == choice },
            set: { isOn in
                model.settings.prefs.spokenLanguage = isOn ? choice : .automatic
                session.notice = nil
                session.restartIfListening()
            }
        )
    }
}

/// One tap changes the language of the other person. Shown in travel mode.
struct QuickLanguages: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(languages) { language in
                    let isActive = language.id == model.session.second.id
                    Button {
                        model.setLanguage(language, for: .second)
                    } label: {
                        Text(verbatim: language.name)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(isActive ? AnyShapeStyle(Theme.translation.opacity(0.18)) : AnyShapeStyle(.quaternary), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private var languages: [Language] {
        model.settings.prefs.favoriteLanguages
            .filter { $0 != model.session.first.id }
            .map { model.languages.language($0) }
    }
}

/// The full list with search and favourites.
struct LanguagePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    let side: LanguageChoice

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    Section("Favorites") {
                        ForEach(model.languages.all.filter { isFavorite($0) }) { row($0) }
                    }
                }
                Section("All languages") {
                    ForEach(results) { row($0) }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(side == .first ? "First language" : "Second language")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .overlay { if results.isEmpty { ContentUnavailableView.search(text: search) } }
        }
    }

    private func row(_ language: Language) -> some View {
        let isCurrent = language.id == (side == .first ? model.session.first.id : model.session.second.id)
        return HStack {
            Button {
                model.setLanguage(language, for: side)
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: language.name).foregroundStyle(.primary)
                        Text(verbatim: language.nativeName).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isCurrent { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            Button { toggleFavorite(language) } label: {
                Image(systemName: isFavorite(language) ? "star.fill" : "star").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel(Text(isFavorite(language) ? "Remove from favorites" : "Add to favorites"))
        }
    }

    private var results: [Language] {
        let query = search.trimmed
        let sorted = model.languages.all.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        guard !query.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.localizedStandardContains(query) || $0.nativeName.localizedStandardContains(query)
        }
    }

    private func isFavorite(_ language: Language) -> Bool {
        model.settings.prefs.favoriteLanguages.contains(language.id)
    }

    private func toggleFavorite(_ language: Language) {
        if isFavorite(language) {
            model.settings.prefs.favoriteLanguages.removeAll { $0 == language.id }
        } else {
            model.settings.prefs.favoriteLanguages.append(language.id)
        }
    }
}
