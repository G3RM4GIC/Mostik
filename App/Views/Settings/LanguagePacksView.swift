import SwiftUI
import Translation

/// Shows for each language what works offline, and downloads what is missing.
struct LanguagePacksView: View {
    @Environment(AppModel.self) private var model
    @State private var showsAll = false

    private var packs: LanguagePackManager { model.packs }
    private var partner: Language { model.session.first }

    private var languages: [Language] {
        if showsAll { return model.languages.all }
        let ids = [model.session.first.id, model.session.second.id] + model.settings.prefs.favoriteLanguages
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.map { model.languages.language($0) }
    }

    var body: some View {
        List {
            Section {
                ForEach(languages) { language in
                    PackRow(language: language, partner: language.id == partner.id ? model.session.second : partner)
                }
                if !showsAll {
                    Button("Show all languages") { showsAll = true }
                }
            } footer: {
                Text("Translation packs always connect two languages; here that is \(partner.name) and the language shown. iOS manages the packs, shares them between apps and shows the progress of the download.")
            }
            Section("Quality") {
                Text("The packs have one size. You choose the quality with Speed or accuracy in the translation settings, and with better voices in the iOS settings.")
                    .font(.subheadline)
                NavigationLink("Translation") { TranslationSettings() }
                NavigationLink("Voice") { VoiceSettings() }
            }
        }
        .navigationTitle("Offline packs")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .task(id: languages.map(\.id) + [model.session.first.id, model.session.second.id]) { await refresh() }
        .overlay(alignment: .bottom) {
            if let problem = packs.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding()
                    .onTapGesture { packs.problem = nil }
            }
        }
    }

    private func refresh() async {
        await packs.refresh(languages, first: model.session.first, second: model.session.second)
    }
}

private struct PackRow: View {
    @Environment(AppModel.self) private var model
    let language: Language
    let partner: Language

    var body: some View {
        let pack = model.packs.pack(for: language)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: language.name).font(.headline)
                Spacer()
                if let pack, pack.translation == .installed, pack.speech == .installed {
                    Label("Ready offline", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            if let pack {
                line("Translation", state: pack.translation) {
                    TranslationDownloadButton(source: language, target: partner)
                }
                line("Speech recognition", state: pack.speech) { speechDownload }
                HStack {
                    Text("Voice output")
                    Spacer()
                    Text(verbatim: pack.voice.title).foregroundStyle(.secondary)
                }
                .font(.subheadline)
            } else {
                ProgressView()
            }
        }
        .padding(.vertical, 4)
    }

    private func line(_ title: LocalizedStringKey, state: PackState, @ViewBuilder download: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            switch state {
            case .installed: Text("Installed").foregroundStyle(.secondary)
            case .available: download()
            case .downloading: Text("Downloading…").foregroundStyle(.secondary)
            case .unsupported: Text("Not available").foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
    }

    @ViewBuilder
    private var speechDownload: some View {
        if let progress = model.packs.speechDownloads[language.id] {
            ProgressView(value: progress).frame(width: 90)
        } else if LanguagePackManager.canDownloadSpeech {
            Button("Download") { Task { await model.packs.downloadSpeech(for: language) } }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.network.isOnline)
        } else {
            // iOS 18 downloads the model when the dictation language is added.
            Button("Open iOS Settings") { SystemSettings.open() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

/// Asks iOS to download a translation pack. iOS shows its own dialog with the progress.
struct TranslationDownloadButton: View {
    @Environment(AppModel.self) private var model
    @State private var configuration: TranslationSession.Configuration?
    @State private var isWorking = false
    let source: Language
    let target: Language
    var onInstalled: () -> Void = {}

    var body: some View {
        Button("Download") {
            isWorking = true
            if configuration == nil {
                configuration = TranslationSession.Configuration(source: source.localeLanguage, target: target.localeLanguage)
            } else {
                configuration?.invalidate()
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(isWorking || !model.network.isOnline)
        .translationTask(configuration) { session in
            do {
                try await session.prepareTranslation()
                await finished(isInstalled: true)
            } catch {
                // The person closed the dialog, or the download failed. The button works again.
                await finished(isInstalled: false)
            }
        }
    }

    @MainActor
    private func finished(isInstalled: Bool) async {
        isWorking = false
        guard isInstalled else { return }
        model.translation.apple.refreshAvailability()
        await model.packs.refresh(
            model.packs.packs.map(\.language), first: model.session.first, second: model.session.second
        )
        model.session.retryFailedTranslations()
        onInstalled()
    }
}
