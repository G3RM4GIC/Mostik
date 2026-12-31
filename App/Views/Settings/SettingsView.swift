import AVFAudio
import Combine
import SwiftUI

/// Settings, split into a few pages so that nobody has to search through a long list.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { LanguagePacksView() } label: { row("Languages and offline packs", "globe", .blue) }
                    NavigationLink { ListeningSettings() } label: { row("Listening", "mic", .red) }
                    NavigationLink { TranslationSettings() } label: { row("Translation", "character.bubble", .orange) }
                    NavigationLink { VoiceSettings() } label: { row("Voice", "speaker.wave.2", .purple) }
                    NavigationLink { DisplaySettings() } label: { row("Display", "textformat.size", .teal) }
                }
                Section {
                    NavigationLink { PrivacySettings() } label: { row("History and privacy", "hand.raised", .green) }
                    NavigationLink { EnergySettings() } label: { row("Battery and background", "battery.100percent", .yellow) }
                    NavigationLink { ShortcutsHelp() } label: { row("Siri, widgets and Watch", "sparkles", .indigo) }
                }
                Section {
                    LabeledContent("Version", value: Self.version)
                } footer: {
                    Text("No ads, no tracking, no account.")
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "–"
        let build = info["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }
}

// MARK: - Listening

struct ListeningSettings: View {
    @Environment(AppModel.self) private var model
    @State private var inputs: [MicrophoneChoice] = []
    @State private var before: Preferences?

    struct MicrophoneChoice: Identifiable, Hashable {
        let id: String
        let name: String
    }

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                Picker("Microphone button", selection: $settings.prefs.inputMode) {
                    ForEach(InputMode.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                Picker("Microphone", selection: $settings.prefs.preferredInputUID) {
                    Text("Automatic").tag(String?.none)
                    ForEach(inputs) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                }
            } footer: {
                Text("Headsets, hearing aids and external microphones appear here as soon as they are connected.")
            }

            Section {
                LabeledSlider(
                    title: "Microphone sensitivity", value: $settings.prefs.microphoneSensitivity, range: 0...1, step: 0.05,
                    low: "Loud surroundings", high: "Quiet voices"
                )
                Toggle("Noise filter", isOn: $settings.prefs.noiseFilter)
            } footer: {
                Text("The filter removes background noise and the echo of the loudspeaker.")
            }

            Section {
                LabeledSlider(
                    title: "Pause that ends a sentence", value: $settings.prefs.pauseLength, range: 0.4...3, step: 0.1,
                    low: "Short", high: "Long",
                    format: { String(localized: "\($0.formatted(.number.precision(.fractionLength(1)))) seconds") }
                )
            } footer: {
                Text("Choose a longer pause for people who speak slowly or think while speaking.")
            }

            Section {
                Toggle("Leave out filler words", isOn: $settings.prefs.filterFillers)
                Toggle("Label speakers", isOn: $settings.prefs.labelSpeakers)
                if settings.prefs.labelSpeakers {
                    Stepper(value: $settings.prefs.maximumSpeakers, in: 2...6) {
                        LabeledContent("Speakers at most", value: settings.prefs.maximumSpeakers.formatted())
                    }
                }
            } footer: {
                Text("In a conversation, speakers are told apart by language. In a meeting the app compares voices. This is an estimate and works best when people do not talk at the same time.")
            }

            Section {
                Toggle("Allow Apple's online recognition", isOn: $settings.prefs.allowsAppleServerSpeech)
            } footer: {
                Text("Only for languages without offline recognition. Your speech is then sent to Apple. Off by default.")
            }
        }
        .navigationTitle("Listening")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            before = model.settings.prefs
            loadInputs()
        }
        .onReceive(NotificationCenter.default.publisher(for: AudioCapture.routeDidChange).receive(on: DispatchQueue.main)) { _ in loadInputs() }
        .onDisappear { if before != model.settings.prefs { model.session.restartIfListening() } }
    }

    private func loadInputs() {
        inputs = AudioCapture.availableInputs().map { MicrophoneChoice(id: $0.uid, name: $0.portName) }
        // Keep a chosen microphone in the list while it is unplugged.
        if let uid = model.settings.prefs.preferredInputUID, !inputs.contains(where: { $0.id == uid }) {
            inputs.append(MicrophoneChoice(id: uid, name: String(localized: "Not connected")))
        }
    }
}

/// A slider with a title, its value and a description of both ends.
struct LabeledSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let low: LocalizedStringKey
    let high: LocalizedStringKey
    var format: ((Double) -> String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                if let format { Text(verbatim: format(value)).foregroundStyle(.secondary).monospacedDigit() }
            }
            Slider(value: $value, in: range, step: step) { Text(title) }
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Translation

struct TranslationSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                Picker("Form of address", selection: $settings.prefs.formality) {
                    ForEach(Formality.allCases) { Text(verbatim: $0.title).tag($0) }
                }
            } footer: {
                Text("For German and Russian. On this device the app adapts sentences with grammar rules, which works for everyday sentences but not for every special case.")
            }
            Section {
                Picker("Speed or accuracy", selection: $settings.prefs.priority) {
                    ForEach(TranslationPriority.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Speed or accuracy")
            } footer: {
                Text(verbatim: settings.prefs.priority.summary)
            }
            Section {
                NavigationLink("Glossary") { GlossaryView() }
                Toggle("Protect names", isOn: $settings.prefs.protectsNames)
            } footer: {
                Text("Names stay names: Mr. Schneider does not become Mr. Tailor.")
            }
            Section {
                NavigationLink { CloudSettings() } label: {
                    LabeledContent("Cloud translation") { Text(settings.prefs.cloudEnabled ? "On" : "Off") }
                }
            } footer: {
                Text("Optional, for higher quality. Off by default.")
            }
        }
        .navigationTitle("Translation")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.translation.forgetCache() }
    }
}

/// Explains exactly what is sent before the cloud can be switched on.
struct CloudSettings: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var hasKey = CloudTranslator.isConfigured
    @State private var asksForConsent = false
    @State private var testResult: String?
    @State private var isTesting = false

    var body: some View {
        Form {
            Section {
                Toggle("Translate finished sentences with DeepL", isOn: Binding(
                    get: { model.settings.prefs.cloudEnabled },
                    set: { isOn in if isOn { asksForConsent = true } else { model.settings.prefs.cloudEnabled = false } }
                ))
                .disabled(!hasKey)
            } footer: {
                Text("Only the recognised text is sent, never sound. A cloud symbol shows when it is active. In travel mode and without internet the app always translates on this device.")
            }
            if CloudTranslator.proxyURL == nil {
                Section {
                    SecureField("DeepL API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save key") {
                        KeychainStore.save(key, for: CloudTranslator.keychainAccount)
                        key = ""
                        hasKey = CloudTranslator.isConfigured
                        testResult = nil
                    }
                    .disabled(key.trimmed.isEmpty)
                    if hasKey {
                        Button("Delete key", role: .destructive) {
                            KeychainStore.delete(CloudTranslator.keychainAccount)
                            hasKey = false
                            model.settings.prefs.cloudEnabled = false
                        }
                    }
                } header: {
                    Text("Your own key")
                } footer: {
                    Text("You get a key at deepl.com under API. It is stored in the keychain of this device.")
                }
            }
            if hasKey {
                Section {
                    Button("Test connection") { Task { await test() } }.disabled(isTesting)
                    if let testResult { Text(verbatim: testResult).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Cloud translation")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Send texts to DeepL?", isPresented: $asksForConsent) {
            Button("Allow") { model.settings.prefs.cloudEnabled = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every finished sentence is sent to DeepL SE in Germany for translation. Please do not use this for confidential conversations. You can switch it off at any time.")
        }
    }

    private func test() async {
        isTesting = true
        defer { isTesting = false }
        do {
            testResult = try await CloudTranslator().translate(
                "Guten Tag!", from: .german, to: .russian, formality: .automatic
            )
        } catch {
            testResult = error.localizedDescription
        }
    }
}

// MARK: - Voice

struct VoiceSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                Toggle("Speak translations automatically", isOn: $settings.prefs.autoSpeak)
                Toggle("Speak the original first", isOn: $settings.prefs.speaksOriginal)
            } footer: {
                Text("While the app speaks, it does not listen, unless you use headphones or hearing aids.")
            }
            Section {
                LabeledSlider(
                    title: "Speed", value: $settings.prefs.speechRate, range: 0.3...0.62, step: 0.02, low: "Slow", high: "Fast"
                )
                Picker("Preferred voice", selection: $settings.prefs.voiceGender) {
                    ForEach(VoiceGender.allCases) { Text(verbatim: $0.title).tag($0) }
                }
            }
            VoiceSection(language: model.session.first)
            VoiceSection(language: model.session.second)
            Section {
                Button("Open iOS Settings") { SystemSettings.open() }
            } footer: {
                Text("You can download more natural voices in the iOS settings under Accessibility, Read and Speak, Voices.")
            }
        }
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.voice.stop() }
    }
}

private struct VoiceSection: View {
    @Environment(AppModel.self) private var model
    let language: Language

    private var sample: String {
        switch language.code {
        case "de": "Guten Tag! So klingt diese Stimme."
        case "ru": "Добрый день! Так звучит этот голос."
        default: "Hello! This is how this voice sounds."
        }
    }

    var body: some View {
        let voices = SpeechOutput.voices(for: language)
        Section {
            if voices.isEmpty {
                Text("No voice installed").foregroundStyle(.secondary)
            } else {
                Picker("Voice", selection: Binding(
                    get: { model.settings.prefs.voiceIDs[language.id] },
                    set: { model.settings.prefs.voiceIDs[language.id] = $0 }
                )) {
                    Text("Automatic").tag(String?.none)
                    ForEach(voices, id: \.identifier) { voice in
                        Text(verbatim: Self.title(of: voice)).tag(Optional(voice.identifier))
                    }
                }
                Button("Listen", systemImage: "play.fill") { model.voice.speak(sample, in: language) }
            }
        } header: {
            Text(verbatim: language.name)
        }
    }

    private static func title(of voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: String(localized: "\(voice.name) (premium)")
        case .enhanced: String(localized: "\(voice.name) (enhanced)")
        default: voice.name
        }
    }
}

// MARK: - Display

struct DisplaySettings: View {
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "Guten Tag").foregroundStyle(Theme.original)
                    Text(verbatim: "Добрый день").foregroundStyle(Theme.translation)
                }
                .font(.system(size: CGFloat(settings.prefs.textSize) * scale, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
                LabeledSlider(
                    title: "Text size", value: $settings.prefs.textSize, range: 16...72, step: 2, low: "Small", high: "Very large"
                )
            } footer: {
                Text("The text also follows the text size in the iOS settings.")
            }
            Section {
                Picker("Appearance", selection: $settings.prefs.appearance) {
                    ForEach(Appearance.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                Toggle("High contrast", isOn: $settings.prefs.highContrast)
                Picker("Layout", selection: $settings.prefs.layout) {
                    ForEach(TranscriptLayout.allCases) { Text(verbatim: $0.title).tag($0) }
                }
            }
            Section {
                Toggle("Show times", isOn: $settings.prefs.showsTimestamps)
                Toggle("Show pronunciation", isOn: $settings.prefs.showsPhonetics)
                Toggle("Vibrate for new sentences", isOn: $settings.prefs.haptics)
                Toggle("Keep the screen on while listening", isOn: $settings.prefs.keepsScreenOn)
            }
        }
        .navigationTitle("Display")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Energy

struct EnergySettings: View {
    @Environment(AppModel.self) private var model
    @State private var before: Preferences?

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                Toggle("Battery saver", isOn: $settings.prefs.batterySaver)
            } footer: {
                Text("Listens for one language at a time, skips silence, translates less often while you speak and leaves out animations. Also active in the Low Power Mode of iOS.")
            }
            Section {
                Toggle("Keep listening in the background", isOn: $settings.prefs.continuesInBackground)
            } footer: {
                Text("For long meetings. iOS shows an orange dot while the microphone is on, and you can stop from the Lock Screen. Without this option the app stops listening when you leave it.")
            }
        }
        .navigationTitle("Battery and background")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { before = model.settings.prefs }
        .onDisappear { if before != model.settings.prefs { model.session.restartIfListening() } }
    }
}

// MARK: - Help

struct ShortcutsHelp: View {
    private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Mostik"

    var body: some View {
        List {
            Section("Siri") {
                Text("Say “Start \(appName)” or “Translate with \(appName)”. In the Shortcuts app you can also translate text in your own automations.")
            }
            Section("Widgets") {
                Text("Touch and hold the Home Screen, tap Edit and add the widget. There is also a button for Control Center, the Lock Screen and the Action button.")
            }
            Section("Apple Watch") {
                Text("While the app listens, its status appears in the Smart Stack of your watch.")
            }
        }
        .navigationTitle("Siri, widgets and Watch")
        .navigationBarTitleDisplayMode(.inline)
    }
}
