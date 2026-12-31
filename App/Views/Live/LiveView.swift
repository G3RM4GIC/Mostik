import SwiftUI

/// The main screen: languages at the top, original and translation in the middle, controls below.
struct LiveView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var selected: Utterance?
    @State private var showsPhrases = false
    @State private var showsSharing = false

    private var session: LiveSession { model.session }
    private var prefs: Preferences { model.settings.prefs }

    var body: some View {
        @Bindable var bindable = model

        NavigationStack {
            VStack(spacing: 10) {
                LanguageBar()
                if prefs.mode == .travel { QuickLanguages() }
                if let notice = session.notice { NoticeBanner(notice: notice) }
                transcript
                ControlBar(showsPhrases: $showsPhrases)
            }
            .animation(.smooth(duration: 0.25), value: session.notice)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarItems }
            .sheet(item: $selected) { utterance in
                UtteranceDetailView(utterance: utterance)
            }
            .sheet(isPresented: $showsPhrases) {
                PhrasePicker()
            }
            .sheet(isPresented: $showsSharing) {
                ShareHubView()
            }
            .sheet(isPresented: $bindable.showsTextInput) {
                TextInputView()
            }
        }
    }

    // MARK: Transcript

    @ViewBuilder
    private var transcript: some View {
        if prefs.layout == .compact || !prefs.mode.translates {
            TranscriptPane(kind: prefs.mode.translates ? .both : .original, selected: $selected)
                .padding(.horizontal, 12)
        } else {
            // Side by side on iPad, one above the other on iPhone.
            let layout = widthClass == .regular
                ? AnyLayout(HStackLayout(spacing: 12))
                : AnyLayout(VStackLayout(spacing: 10))
            layout {
                TranscriptPane(kind: .original, selected: $selected)
                TranscriptPane(kind: .translation, selected: $selected)
            }
            .padding(.horizontal, 12)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            StatusChip()
        }
        ToolbarItem(placement: .principal) {
            ModeMenu()
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Share", systemImage: "square.and.arrow.up") { showsSharing = true }
        }
        ToolbarItem(placement: .topBarTrailing) {
            OptionsMenu()
        }
    }
}

/// Chooses between conversation, travel, meeting and notes.
private struct ModeMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let mode = model.settings.prefs.mode
        Menu {
            Picker("Mode", selection: Binding(get: { mode }, set: { model.setMode($0) })) {
                ForEach(SessionMode.allCases) { mode in
                    Label {
                        Text(verbatim: mode.title)
                        Text(verbatim: mode.summary)
                    } icon: {
                        Image(systemName: mode.symbol)
                    }
                    .tag(mode)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: mode.title).font(.headline)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
            .foregroundStyle(.primary)
        }
        .accessibilityLabel(Text("Mode: \(mode.title)"))
    }
}

/// Settings that people change during a session.
private struct OptionsMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings

        Menu("Options", systemImage: "ellipsis.circle") {
            Section {
                Toggle("Speak translations", systemImage: "speaker.wave.2", isOn: $settings.prefs.autoSpeak)
                Toggle("Hold to talk", systemImage: "hand.tap", isOn: Binding(
                    get: { model.settings.prefs.inputMode == .pushToTalk },
                    set: { isOn in
                        model.session.stop()
                        model.settings.prefs.inputMode = isOn ? .pushToTalk : .continuous
                    }
                ))
                Toggle("Compact list", systemImage: "list.bullet", isOn: Binding(
                    get: { model.settings.prefs.layout == .compact },
                    set: { model.settings.prefs.layout = $0 ? .compact : .panes }
                ))
                Toggle("Show pronunciation", systemImage: "character.phonetic", isOn: $settings.prefs.showsPhonetics)
            }
            Section {
                Button("Larger text", systemImage: "textformat.size.larger") {
                    model.settings.prefs.textSize = min(72, model.settings.prefs.textSize + 4)
                }
                Button("Smaller text", systemImage: "textformat.size.smaller") {
                    model.settings.prefs.textSize = max(16, model.settings.prefs.textSize - 4)
                }
            }
            Section {
                Button("New conversation", systemImage: "plus.bubble") { model.session.startNewConversation() }
                    .disabled(model.session.utterances.isEmpty)
            }
        }
    }
}

/// The row of controls at the bottom.
struct ControlBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showsPhrases: Bool

    private var session: LiveSession { model.session }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                button("Type", symbol: "keyboard") { model.showsTextInput = true }
                button("Phrases", symbol: "text.bubble") { showsPhrases = true }
                MicrophoneButton()
                button("Show", symbol: "arrow.up.left.and.arrow.down.right") { model.stage = .show }
                button("Face to face", symbol: "person.line.dotted.person") { model.stage = .faceToFace }
            }
            Text(verbatim: hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .floatingBar()
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func button(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium)).frame(height: 24)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var hint: String {
        switch session.phase {
        case .idle:
            return model.settings.prefs.inputMode == .pushToTalk
                ? String(localized: "Hold the button while you speak")
                : String(localized: "Tap the microphone to start")
        case .preparing:
            return String(localized: "One moment…")
        case .listening:
            switch session.activeSide {
            case .automatic: return String(localized: "Listening for \(session.first.name) and \(session.second.name)")
            case .first: return String(localized: "Listening for \(session.first.name)")
            case .second: return String(localized: "Listening for \(session.second.name)")
            }
        case .finishing:
            return String(localized: "Finishing the last sentence…")
        }
    }
}
