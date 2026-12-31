import SwiftUI

/// A scrolling list of sentences: only originals, only translations, or both in one compact list.
struct TranscriptPane: View {
    enum Kind {
        case original, translation, both
    }

    @Environment(AppModel.self) private var model
    let kind: Kind
    @Binding var selected: Utterance?
    /// False while the person reads older sentences.
    @State private var followsNewText = true

    private static let end = "end"
    private var session: LiveSession { model.session }
    private var prefs: Preferences { model.settings.prefs }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if session.utterances.isEmpty, session.draft.isEmpty {
                placeholder
            } else {
                sentences
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(paneColor, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(color.opacity(prefs.highContrast ? 1 : 0.18), lineWidth: prefs.highContrast ? 2 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    // MARK: Look

    private var color: Color { kind == .translation ? Theme.translation : Theme.original }

    private var paneColor: Color {
        prefs.highContrast ? Color(uiColor: .systemBackground) : color.opacity(0.06)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(title).font(.footnote.weight(.semibold))
            Spacer()
            if kind != .original, model.voice.isSpeaking {
                Button { model.voice.stop() } label: {
                    Label("Stop speaking", systemImage: "speaker.slash.fill").labelStyle(.iconOnly).frame(width: 44, height: 32)
                }
            }
        }
        .foregroundStyle(color)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var title: LocalizedStringKey {
        switch kind {
        case .original: prefs.mode == .notes ? "Transcript" : "Original"
        case .translation: "Translation"
        case .both: "Original and translation"
        }
    }

    private var placeholder: some View {
        Text(placeholderText)
            .font(.title3)
            .foregroundStyle(.secondary)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var placeholderText: String {
        if kind == .translation { return String(localized: "The translation appears here while you speak.") }
        if prefs.mode == .notes { return String(localized: "Tap the microphone. Everything you say is written down here.") }
        return String(localized: "Tap the microphone and speak \(session.first.name) or \(session.second.name).")
    }

    // MARK: Sentences

    private var sentences: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: prefs.layout == .compact ? 12 : 18) {
                    ForEach(session.utterances) { utterance in
                        let isLatest = session.draft.isEmpty && utterance.id == session.utterances.last?.id
                        Button { selected = utterance } label: {
                            SentenceView(utterance: utterance, kind: kind, isLatest: isLatest)
                        }
                        .buttonStyle(.plain)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityHint(Text("Shows alternatives and actions."))
                    }
                    if !session.draft.isEmpty { DraftView(kind: kind) }
                    Color.clear.frame(height: 1).id(Self.end)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { followsNewText = false }
            }
            .onChange(of: session.utterances.count) { scrollToEnd(proxy) }
            .onChange(of: session.draft) { scrollToEnd(proxy) }
            .onChange(of: session.utterances.last?.translatedText) { scrollToEnd(proxy) }
            .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
            .overlay(alignment: .bottomTrailing) {
                if !followsNewText {
                    Button {
                        followsNewText = true
                        scrollToEnd(proxy)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.body.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(color, in: Circle())
                    }
                    .padding(12)
                    .accessibilityLabel(Text("Go to the newest sentence"))
                }
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        guard followsNewText else { return }
        if model.session.savesEnergy {
            proxy.scrollTo(Self.end, anchor: .bottom)
        } else {
            withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
        }
    }
}

/// One finished sentence.
struct SentenceView: View {
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1
    let utterance: Utterance
    let kind: TranscriptPane.Kind
    let isLatest: Bool

    private var prefs: Preferences { model.settings.prefs }
    private var source: Language { model.languages.language(utterance.sourceLanguage) }
    private var target: Language { model.languages.language(utterance.targetLanguage) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            details
            if kind != .translation { original }
            if kind != .original { translation }
        }
        .opacity(isLatest || prefs.highContrast ? 1 : 0.72)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        HStack(spacing: 8) {
            if prefs.showsTimestamps {
                Text(utterance.createdAt, format: .dateTime.hour().minute().second()).monospacedDigit()
            }
            if let label = model.session.speakerLabel(for: utterance) {
                Text(verbatim: label).fontWeight(.semibold).foregroundStyle(Theme.speaker(utterance.speakerIndex ?? 1))
            }
            if utterance.isFavorite {
                Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel(Text("Favorite"))
            }
            if kind != .original { QualityBars(quality: utterance.quality) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: utterance.originalText)
                .font(.system(size: size(for: .original), weight: kind == .both ? .regular : .medium))
                .foregroundStyle(kind == .both ? Theme.original : .primary)
                .textDirection(of: source)
            phonetics(utterance.originalText, language: source, reader: target)
        }
    }

    @ViewBuilder
    private var translation: some View {
        if utterance.translationFailed {
            Label("Not translated. Tap for options.", systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(Theme.translation)
        } else if utterance.translatedText.isEmpty {
            ProgressView().padding(.vertical, 6).accessibilityLabel(Text("Translating"))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(TextHighlighter.attributed(
                    utterance.translatedText,
                    highlight: model.voice.speakingID == utterance.id ? model.voice.spokenRange : nil,
                    color: Theme.translation
                ))
                .font(.system(size: size(for: .translation), weight: .semibold))
                .foregroundStyle(Theme.translation)
                .textDirection(of: target)
                phonetics(utterance.translatedText, language: target, reader: source)
            }
        }
    }

    @ViewBuilder
    private func phonetics(_ text: String, language: Language, reader: Language) -> some View {
        if prefs.showsPhonetics, let reading = Phonetics.reading(of: text, in: language, for: reader) {
            Text(verbatim: reading).font(.subheadline).italic().foregroundStyle(.secondary)
        }
    }

    /// The size from the settings, enlarged further by the text size of iOS.
    private func size(for part: TranscriptPane.Kind) -> CGFloat {
        let base = CGFloat(prefs.textSize) * scale
        return kind == .both && part == .original ? max(14, base * 0.62) : base
    }
}

/// The sentence that is being spoken right now. The newest word is highlighted.
struct DraftView: View {
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1
    let kind: TranscriptPane.Kind

    var body: some View {
        let draft = model.session.draft
        let source = draft.language ?? model.session.first
        let target = model.session.counterpart(of: source)
        let size = CGFloat(model.settings.prefs.textSize) * scale

        VStack(alignment: .leading, spacing: 4) {
            if kind != .translation {
                Text(TextHighlighter.attributed(
                    draft.original, highlight: TextHighlighter.lastWord(in: draft.original), color: Theme.original
                ))
                .font(.system(size: kind == .both ? max(14, size * 0.62) : size, weight: .medium))
                .foregroundStyle(kind == .both ? Theme.original : .primary)
                .textDirection(of: source)
            }
            if kind != .original {
                if draft.translation.isEmpty {
                    Text(verbatim: "…").font(.system(size: size, weight: .semibold)).foregroundStyle(.tertiary)
                } else {
                    Text(verbatim: draft.translation)
                        .font(.system(size: size, weight: .semibold))
                        .foregroundStyle(Theme.translation.opacity(0.85))
                        .textDirection(of: target)
                        .contentTransition(.opacity)
                }
            }
        }
        .animation(model.session.savesEnergy ? nil : .smooth(duration: 0.2), value: draft)
        // VoiceOver reads finished sentences only, otherwise it would never stop talking.
        .accessibilityHidden(true)
    }
}
