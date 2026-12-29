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
    // ... full implementation in project
}
