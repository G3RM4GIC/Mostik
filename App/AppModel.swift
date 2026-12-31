import Foundation
import Observation
import SwiftUI

enum AppTab: Hashable {
    case live, camera, phrases, history, settings
}

/// Full-screen views for the other person.
enum Stage: Equatable {
    /// Only the translation, as large as possible.
    case show
    /// Two halves for two people sitting opposite each other.
    case faceToFace
}

/// Creates all services once and connects them. Views read it from the environment.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let settings: AppSettings
    let network: NetworkMonitor
    let languages: LanguageCatalog
    let history: HistoryStore
    let translation: TranslationService
    let voice: SpeechOutput
    let packs: LanguagePackManager
    let session: LiveSession
    let lock: AppLock
    let browserShare: BrowserShare
    let peers: PeerSession
    let status: SystemStatus

    var selectedTab = AppTab.live
    var stage: Stage?
    /// Sheets that can be opened from several places.
    var showsLanguagePacks = false
    var showsTextInput = false

    private init() {
        let settings = AppSettings()
        let network = NetworkMonitor()
        let languages = LanguageCatalog()
        let history = HistoryStore()
        let translation = TranslationService(settings: settings, network: network, history: history)
        let voice = SpeechOutput(settings: settings)
        let session = LiveSession(
            settings: settings, languages: languages, history: history,
            translation: translation, voice: voice, network: network
        )
        let peers = PeerSession()

        self.settings = settings
        self.network = network
        self.languages = languages
        self.history = history
        self.translation = translation
        self.voice = voice
        self.packs = LanguagePackManager(translation: translation)
        self.session = session
        self.lock = AppLock()
        self.browserShare = BrowserShare()
        self.peers = peers
        self.status = SystemStatus(settings: settings)

        session.onChange = { [weak self] change in self?.sessionChanged(change) }
        peers.onMessage = { [weak session] message, sender in session?.receive(message, from: sender) }
    }

    // MARK: Life cycle

    func appDidStart() async {
        status.cleanUp()
        history.setIncludedInBackup(settings.prefs.includesHistoryInBackup)
        history.deleteConversations(olderThan: settings.prefs.autoDeleteDays, except: nil)
        if history.startedOver {
            session.notice = Notice(
                symbol: "exclamationmark.triangle",
                message: String(localized: "The saved history was damaged. The app kept a copy and started a new one.")
            )
        }
        await languages.refresh()
    }

    func phaseChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            lock.appDidReturn()
            handlePendingAction()
        case .background:
            lock.appDidLeave()
            // Without the background option the microphone never stays on unnoticed.
            if session.isActive, !settings.prefs.continuesInBackground { session.stop() }
        default:
            break
        }
    }

    /// Carries out what a widget, Siri or a link asked for.
    func handlePendingAction() {
        guard settings.prefs.hasCompletedOnboarding, let action = PendingAction.take() else { return }
        perform(action)
    }

    func perform(_ action: PendingAction) {
        switch action {
        case .listen:
            selectedTab = .live
            session.start()
        case .stop:
            session.stop()
        case .show:
            selectedTab = .live
            stage = .show
        case .camera:
            stage = nil
            selectedTab = .camera
        case .phrases:
            stage = nil
            selectedTab = .phrases
        case .type:
            stage = nil
            selectedTab = .live
            showsTextInput = true
        }
    }

    private func sessionChanged(_ change: LiveSession.Change) {
        switch change {
        case .listening(let isListening):
            status.listeningChanged(isListening)
        case .draft:
            break
        case .sentence(let utterance):
            status.sentenceAdded(utterance, isListening: session.phase == .listening)
            sendToPeer(utterance)
        }
        browserShare.publish(session)
    }

    private func sendToPeer(_ utterance: Utterance) {
        // Only own, translated sentences travel to the other device.
        guard peers.isConnected, utterance.author == nil,
              !utterance.translatedText.isEmpty, utterance.engine != .none else { return }
        peers.send(PeerSession.Message(
            id: utterance.id, original: utterance.originalText, translation: utterance.translatedText,
            source: utterance.sourceLanguage, target: utterance.targetLanguage, date: utterance.createdAt
        ))
    }

    // MARK: Languages

    /// Chooses a language for one side. Picking the language of the other side swaps both.
    func setLanguage(_ language: Language, for side: LanguageChoice) {
        var prefs = settings.prefs
        let old = (first: prefs.firstLanguage, second: prefs.secondLanguage)
        switch side {
        case .second:
            prefs.secondLanguage = language.id
            if language.id == old.first { prefs.firstLanguage = old.second }
        default:
            prefs.firstLanguage = language.id
            if language.id == old.second { prefs.secondLanguage = old.first }
        }
        guard prefs != settings.prefs else { return }
        settings.prefs = prefs
        languagesChanged()
    }

    func swapLanguages() {
        var prefs = settings.prefs
        (prefs.firstLanguage, prefs.secondLanguage) = (prefs.secondLanguage, prefs.firstLanguage)
        settings.prefs = prefs
        languagesChanged()
    }

    private func languagesChanged() {
        session.notice = nil
        session.restartIfListening()
        status.settingsChanged(isListening: session.isActive)
    }

    /// Switches the kind of session and sets what usually fits.
    func setMode(_ mode: SessionMode) {
        guard settings.prefs.mode != mode else { return }
        settings.prefs.mode = mode
        // A meeting is a session of its own, so it does not continue the last conversation.
        session.startNewConversation()
        session.restartIfListening()
    }

    // MARK: Deleting

    func deleteAllConversations() {
        session.stop()
        session.startNewConversation()
        history.deleteAllConversations()
    }

    /// Returns the app to the state after installation.
    func deleteAllData() {
        session.stop()
        session.startNewConversation()
        browserShare.stop()
        peers.stop()
        history.deleteAllData()
        KeychainStore.delete(CloudTranslator.keychainAccount)
        UserDefaults.standard.removeObject(forKey: PeerSession.nameKey)
        TranscriptExporter.deleteExports()
        settings.reset()
        translation.forgetCache()
        status.settingsChanged(isListening: false)
        lock.lock()
        selectedTab = .live
    }
}
