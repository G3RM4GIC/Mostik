import Foundation
import Observation
import SwiftUI

// MARK: - Choices

/// What the session is used for. Each mode only changes sensible defaults,
/// so the main screen stays the same.
enum SessionMode: String, Codable, CaseIterable, Identifiable {
    case conversation, travel, meeting, notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .conversation: String(localized: "Conversation")
        case .travel: String(localized: "Travel")
        case .meeting: String(localized: "Meeting")
        case .notes: String(localized: "Notes only")
        }
    }

    var summary: String {
        switch self {
        case .conversation: String(localized: "Two people, two languages.")
        case .travel: String(localized: "Always offline, with quick language buttons.")
        case .meeting: String(localized: "Long sessions with several speakers.")
        case .notes: String(localized: "Writes along without translating.")
        }
    }

    var symbol: String {
        switch self {
        case .conversation: "bubble.left.and.bubble.right"
        case .travel: "airplane"
        case .meeting: "person.3"
        case .notes: "note.text"
        }
    }

    var translates: Bool { self != .notes }

    /// Several people may share one language, so voices are told apart by sound.
    var tracksVoices: Bool { self == .meeting || self == .notes }
}

enum InputMode: String, Codable, CaseIterable, Identifiable {
    case continuous, pushToTalk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .continuous: String(localized: "Listen continuously")
        case .pushToTalk: String(localized: "Hold to talk")
        }
    }
}

/// Which of the two languages is being spoken.
enum LanguageChoice: String, Codable, CaseIterable, Identifiable {
    case automatic, first, second
    var id: String { rawValue }
}

/// "Sie" or "du", "вы" or "ты".
enum Formality: String, Codable, CaseIterable, Identifiable {
    case automatic, formal, informal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: String(localized: "As spoken")
        case .formal: String(localized: "Formal (Sie, вы)")
        case .informal: String(localized: "Informal (du, ты)")
        }
    }
}

enum TranslationPriority: String, Codable, CaseIterable, Identifiable {
    case fast, balanced, accurate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fast: String(localized: "Fast")
        case .balanced: String(localized: "Balanced")
        case .accurate: String(localized: "Accurate")
        }
    }

    var summary: String {
        switch self {
        case .fast: String(localized: "Translates while you speak and uses the quickest model.")
        case .balanced: String(localized: "Translates while you speak, then refines the finished sentence.")
        case .accurate: String(localized: "Waits for the finished sentence and uses the best model.")
        }
    }
}

enum VoiceGender: String, Codable, CaseIterable, Identifiable {
    case any, female, male

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: String(localized: "Any")
        case .female: String(localized: "Female")
        case .male: String(localized: "Male")
        }
    }
}

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: String(localized: "Automatic")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum TranscriptLayout: String, Codable, CaseIterable, Identifiable {
    case panes, compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panes: String(localized: "Two areas")
        case .compact: String(localized: "Compact list")
        }
    }
}

// MARK: - Preferences

/// Every setting of the app, stored as one JSON document on the device.
/// New properties only need a default value; older saved settings keep working.
struct Preferences: Codable, Equatable {
    // Languages
    var firstLanguage = "de"
    var secondLanguage = "ru"
    var favoriteLanguages = ["de", "ru", "en"]
    var spokenLanguage = LanguageChoice.automatic

    // Session
    var mode = SessionMode.conversation
    var inputMode = InputMode.continuous

    // Listening
    var microphoneSensitivity = 0.5
    var noiseFilter = true
    /// Silence in seconds that finishes a sentence. Longer values help slow speakers.
    var pauseLength = 0.9
    var preferredInputUID: String?
    var filterFillers = true
    var labelSpeakers = true
    var maximumSpeakers = 4
    var allowsAppleServerSpeech = false
    var continuesInBackground = false
    var batterySaver = false

    // Translation
    var formality = Formality.automatic
    var priority = TranslationPriority.balanced
    var protectsNames = true
    var cloudEnabled = false

    // Voice
    var autoSpeak = false
    var speaksOriginal = false
    var speechRate = 0.48
    var voiceGender = VoiceGender.any
    var voiceIDs: [String: String] = [:]

    // Display
    var textSize = 28.0
    var highContrast = false
    var appearance = Appearance.system
    var layout = TranscriptLayout.panes
    var showsTimestamps = true
    var showsPhonetics = false
    var haptics = true
    var keepsScreenOn = true

    // History and privacy
    var savesHistory = true
    /// 0 keeps everything.
    var autoDeleteDays = 0
    var locksHistory = false
    var includesHistoryInBackup = false
    var widgetShowsLastTranslation = false

    var hasCompletedOnboarding = false

    /// Reads saved settings and fills everything that is missing with the defaults.
    static func decode(from data: Data?) -> Preferences {
        let defaults = Preferences()
        guard let data,
              let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let encodedDefaults = try? JSONEncoder().encode(defaults),
              let base = (try? JSONSerialization.jsonObject(with: encodedDefaults)) as? [String: Any]
        else { return defaults }
        let merged = base.merging(saved) { _, savedValue in savedValue }
        guard let mergedData = try? JSONSerialization.data(withJSONObject: merged),
              let preferences = try? JSONDecoder().decode(Preferences.self, from: mergedData)
        else { return defaults }
        return preferences
    }
}

/// Holds the preferences for the views and writes every change to disk.
@MainActor
@Observable
final class AppSettings {
    var prefs: Preferences {
        didSet {
            if prefs != oldValue { save() }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key = "preferences.v1"

    init(defaults: UserDefaults = AppGroup.defaults) {
        self.defaults = defaults
        self.prefs = Preferences.decode(from: defaults.data(forKey: "preferences.v1"))
    }

    func reset() {
        prefs = Preferences()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        defaults.set(data, forKey: key)
    }
}
