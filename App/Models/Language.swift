import Foundation
import Observation
import Speech
import Translation

/// A language the app can listen to, translate and speak.
struct Language: Identifiable, Hashable, Codable, Sendable {
    /// The code that Apple's Translation framework understands, such as "de" or "zh-Hans".
    let id: String
    /// The locale for speech recognition and voices, such as "de-DE".
    let speechLocale: String
}

extension Language {
    static let german = Language(id: "de", speechLocale: "de-DE")
    static let russian = Language(id: "ru", speechLocale: "ru-RU")
    static let english = Language(id: "en", speechLocale: "en-US")

    /// HOW TO ADD A LANGUAGE
    /// Languages that Apple adds in a new iOS version appear by themselves (see `LanguageCatalog`).
    /// Add a line here only to choose a certain regional accent for speech recognition and voices.
    static let known: [Language] = [
        .german,
        .russian,
        .english,
        Language(id: "uk", speechLocale: "uk-UA"),
        Language(id: "pl", speechLocale: "pl-PL"),
        Language(id: "tr", speechLocale: "tr-TR"),
        Language(id: "ar", speechLocale: "ar-SA"),
        Language(id: "fr", speechLocale: "fr-FR"),
        Language(id: "es", speechLocale: "es-ES"),
        Language(id: "it", speechLocale: "it-IT"),
        Language(id: "pt", speechLocale: "pt-BR"),
        Language(id: "nl", speechLocale: "nl-NL"),
        Language(id: "zh-Hans", speechLocale: "zh-CN"),
        Language(id: "zh-Hant", speechLocale: "zh-TW"),
        Language(id: "ja", speechLocale: "ja-JP"),
        Language(id: "ko", speechLocale: "ko-KR"),
        Language(id: "hi", speechLocale: "hi-IN"),
        Language(id: "id", speechLocale: "id-ID"),
        Language(id: "th", speechLocale: "th-TH"),
        Language(id: "vi", speechLocale: "vi-VN")
    ]

    private static let cyrillicCodes: Set<String> = ["ru", "uk", "be", "bg", "mk", "sr", "kk"]
    private static let otherScriptCodes: Set<String> = [
        "ar", "fa", "he", "ur", "zh", "yue", "ja", "ko", "hi", "mr", "ne", "bn", "ta", "te", "th", "el", "ka", "hy"
    ]

    var localeLanguage: Locale.Language { Locale.Language(identifier: id) }
    var locale: Locale { Locale(identifier: speechLocale) }

    /// "de" for German, "zh" for both kinds of Chinese.
    var code: String { id.split(separator: "-").first.map(String.init) ?? id }

    /// The name in the language of the app's interface.
    var name: String { Self.capitalizingFirst(Locale.current.localizedString(forIdentifier: id) ?? id) }

    /// The name in the language itself, for the person across the table.
    var nativeName: String { Self.capitalizingFirst(Locale(identifier: id).localizedString(forIdentifier: id) ?? id) }

    /// Two or three capital letters for narrow places.
    var badge: String { code.uppercased() }

    var isRightToLeft: Bool { localeLanguage.characterDirection == .rightToLeft }
    var usesCyrillic: Bool { Self.cyrillicCodes.contains(code) }
    var usesLatin: Bool { !usesCyrillic && !Self.otherScriptCodes.contains(code) }

    /// Chinese, Japanese and Thai are written without spaces between words.
    var usesSpaces: Bool { !["zh", "yue", "ja", "th"].contains(code) }

    private static func capitalizingFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased() + String(text.dropFirst())
    }
}

/// All languages this device offers. Starts with the built-in list and adds
/// whatever the installed iOS version supports beyond it.
@MainActor
@Observable
final class LanguageCatalog {
    private(set) var all: [Language] = Language.known

    func language(_ id: String) -> Language {
        if let match = all.first(where: { $0.id == id }) { return match }
        return Language(id: id, speechLocale: Self.speechLocale(for: id))
    }

    func refresh() async {
        let supported = await LanguageAvailability().supportedLanguages
        guard !supported.isEmpty else { return }          // The Simulator reports nothing.
        let knownCodes = Set(Language.known.map(\.code))
        let additional = supported
            .compactMap { $0.languageCode?.identifier }
            .filter { !knownCodes.contains($0) }
        let unique = Array(Set(additional)).sorted()
        all = Language.known + unique.map { Language(id: $0, speechLocale: Self.speechLocale(for: $0)) }
    }

    /// Finds the usual region for a language code, for example "he" becomes "he-IL".
    private static func speechLocale(for code: String) -> String {
        let candidates = SFSpeechRecognizer.supportedLocales().filter { $0.language.languageCode?.identifier == code }
        let likelyRegion = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier).region?.identifier
        let match = candidates.first { $0.region?.identifier == likelyRegion } ?? candidates.first
        if let match { return match.identifier(.bcp47) }
        if let likelyRegion { return "\(code)-\(likelyRegion)" }
        return code
    }
}
