import SwiftUI

/// Three short steps on the first start: languages, permissions, offline packs.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    switch step {
                    case 0: WelcomeStep()
                    case 1: PermissionStep()
                    default: PackStep()
                    }
                }
                .frame(maxWidth: 520)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule()
                            .fill(index == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: index == step ? 22 : 8, height: 8)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(Text("Step \(step + 1) of 3"))
                Button(action: next) {
                    Text(step == 2 ? "Start translating" : "Continue").frame(maxWidth: 420)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(24)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .animation(.smooth, value: step)
    }

    private func next() {
        if step < 2 {
            step += 1
        } else {
            model.settings.prefs.hasCompletedOnboarding = true
            model.status.settingsChanged(isListening: false)
        }
    }
}

private struct StepHeader: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 54, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 32)
                .accessibilityHidden(true)
            Text(title)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

private struct WelcomeStep: View {
    var body: some View {
        StepHeader(
            symbol: "bubble.left.and.bubble.right.fill",
            title: "Speak. Understand each other.",
            text: "One person speaks, the other one reads or hears the translation at once. Which languages do you need?"
        )
        LanguageBar()
        Text("You can change the languages at any time.").font(.footnote).foregroundStyle(.secondary)
    }
}

private struct PermissionStep: View {
    @State private var microphone = Permissions.microphone
    @State private var speech = Permissions.speech

    var body: some View {
        StepHeader(
            symbol: "mic.fill",
            title: "Allow listening",
            text: "The app needs the microphone and the speech recognition of iOS. Sound is never saved."
        )
        VStack(spacing: 12) {
            row("Microphone", symbol: "mic", state: microphone) {
                _ = await Permissions.requestMicrophone()
                microphone = Permissions.microphone
            }
            row("Speech recognition", symbol: "waveform", state: speech) {
                _ = await Permissions.requestSpeech()
                speech = Permissions.speech
            }
        }
        if microphone == .denied || speech == .denied {
            Button("Open iOS Settings") { SystemSettings.open() }
        }
    }

    private func row(
        _ title: LocalizedStringKey, symbol: String, state: Permissions.State, request: @escaping () async -> Void
    ) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.headline)
            Spacer()
            switch state {
            case .granted: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel(Text("Allowed"))
            case .denied: Text("Not allowed").foregroundStyle(.secondary)
            case .notAsked: Button("Allow") { Task { await request() } }.buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(minHeight: 60)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct PackStep: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let first = model.session.first
        let second = model.session.second

        StepHeader(
            symbol: "arrow.down.circle.fill",
            title: "Ready without internet",
            text: "Download the languages once, best in a Wi-Fi network. After that everything works offline."
        )
        VStack(spacing: 12) {
            if let pack = model.packs.pack(for: second) {
                row(Text("Translation \(first.name) – \(second.name)"), isReady: pack.translation == .installed, isPossible: pack.translation != .unsupported) {
                    TranslationDownloadButton(source: second, target: first)
                }
            }
            ForEach([first, second]) { language in
                if let pack = model.packs.pack(for: language) {
                    row(Text("Speech recognition \(language.name)"), isReady: pack.speech == .installed, isPossible: pack.speech != .unsupported) {
                        speechButton(for: language)
                    }
                }
            }
            if model.packs.packs.isEmpty { ProgressView() }
        }
        .task { await model.packs.refresh([first, second], first: first, second: second) }
        Text("You can also do this later in the settings.").font(.footnote).foregroundStyle(.secondary)
    }

    private func row(_ title: Text, isReady: Bool, isPossible: Bool, @ViewBuilder button: () -> some View) -> some View {
        HStack {
            title.font(.headline)
            Spacer()
            if isReady {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel(Text("Installed"))
            } else if isPossible {
                button()
            } else {
                Text("Not available").foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(minHeight: 60)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func speechButton(for language: Language) -> some View {
        if let progress = model.packs.speechDownloads[language.id] {
            ProgressView(value: progress).frame(width: 90)
        } else if LanguagePackManager.canDownloadSpeech {
            Button("Download") { Task { await model.packs.downloadSpeech(for: language) } }
                .buttonStyle(.bordered)
                .controlSize(.small)
        } else {
            Button("Open iOS Settings") { SystemSettings.open() }.buttonStyle(.bordered).controlSize(.small)
        }
    }
}
