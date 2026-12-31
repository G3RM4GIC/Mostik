import AVFoundation
import Foundation
import Observation
import Speech

/// Shows what is installed for offline use and downloads what is missing.
///
/// iOS manages the packs itself and shares them between apps. It offers no interface for
/// choosing a pack size; the quality is chosen with "Speed or accuracy" and by the voice.
@MainActor
@Observable
final class LanguagePackManager {
    struct Pack: Identifiable, Equatable {
        var id: String { language.id }
        let language: Language
        /// Translation to and from the partner language.
        var translation: PackState
        var speech: PackState
        var voice: VoiceQuality
    }

    enum VoiceQuality: Int {
        case none, standard, enhanced, premium

        var title: String {
            switch self {
            case .none: String(localized: "No voice")
            case .standard: String(localized: "Standard voice")
            case .enhanced: String(localized: "Enhanced voice")
            case .premium: String(localized: "Premium voice")
            }
        }
    }

    private(set) var packs: [Pack] = []
    private(set) var isRefreshing = false
    /// Progress of running speech downloads by language code, from 0 to 1.
    private(set) var speechDownloads: [String: Double] = [:]
    var problem: String?

    @ObservationIgnored private let translation: TranslationService
    /// The current pair. Its speech models are never given up for another language.
    @ObservationIgnored private var pair: [Language] = []

    init(translation: TranslationService) {
        self.translation = translation
    }

    /// - Parameters first, second: The current pair. Packs connect each language with the first one,
    ///   and the first one with the second.
    func refresh(_ languages: [Language], first: Language, second: Language) async {
        pair = [first, second]
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        translation.apple.refreshAvailability()
        var result: [Pack] = []
        for language in languages {
            let other = language.id == first.id ? second : first
            result.append(Pack(
                language: language,
                translation: await translation.apple.state(from: language, to: other),
                speech: await Self.speechState(for: language),
                voice: Self.voiceQuality(for: language)
            ))
        }
        packs = result
    }

    func pack(for language: Language) -> Pack? {
        packs.first { $0.language.id == language.id }
    }

    // MARK: Speech

    static func speechState(for language: Language) async -> PackState {
        if #available(iOS 26.0, *), let model = await AnalyzerSpeechEngine.model(for: language) {
            switch await AssetInventory.status(forModules: [AnalyzerSpeechEngine.module(for: model)]) {
            case .installed: return .installed
            case .downloading: return .downloading
            case .supported: return .available
            case .unsupported: break
            @unknown default: break
            }
        }
        guard let recognizer = SFSpeechRecognizer(locale: language.locale) else { return .unsupported }
        return recognizer.supportsOnDeviceRecognition ? .installed : .available
    }

    /// True if the app can start the download itself. On iOS 18 the person has to add
    /// the dictation language in the iOS settings.
    static var canDownloadSpeech: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    func downloadSpeech(for language: Language) async {
        guard #available(iOS 26.0, *), let model = await AnalyzerSpeechEngine.model(for: language) else { return }
        guard speechDownloads[language.id] == nil else { return }
        speechDownloads[language.id] = 0
        defer { speechDownloads[language.id] = nil }
        do {
            let module = AnalyzerSpeechEngine.module(for: model)
            await AnalyzerSpeechEngine.makeRoom(for: language, keeping: pair)
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else {
                await update(language)
                return
            }
            let progress = request.progress
            let observer = Task { [weak self] in
                while !Task.isCancelled {
                    self?.speechDownloads[language.id] = progress.fractionCompleted
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            defer { observer.cancel() }
            try await request.downloadAndInstall()
        } catch {
            problem = error.localizedDescription
        }
        await update(language)
    }

    private func update(_ language: Language) async {
        guard let index = packs.firstIndex(where: { $0.language.id == language.id }) else { return }
        let state = await Self.speechState(for: language)
        if packs.indices.contains(index) { packs[index].speech = state }
    }

    // MARK: Voice

    static func voiceQuality(for language: Language) -> VoiceQuality {
        switch SpeechOutput.voices(for: language).first?.quality {
        case .premium: .premium
        case .enhanced: .enhanced
        case .some: .standard
        case nil: .none
        }
    }
}
