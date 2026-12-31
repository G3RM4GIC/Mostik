import Foundation

/// A curated phrasebook that ships with the app (StarterPhrases.json).
///
/// It has two jobs: quick phrases to tap, and a safety net when no language pack is installed.
/// It only answers when it knows exactly this sentence. Similar is not enough,
/// because "eine Allergie" and "keine Allergie" differ by a single letter.
///
/// HOW TO PLUG IN YOUR OWN MODEL
/// A smaller Core ML translation model can be added in the same place: write a type with a
/// `translate` method like the one below and call it in `TranslationService.translate`
/// before the phrasebook.
struct Phrasebook {
    struct Category: Decodable, Identifiable {
        let id: String
        let symbol: String
        let phrases: [Phrase]
    }

    struct Phrase: Decodable, Identifiable, Hashable {
        let id: String
        /// Text by language code: de, ru, en.
        let text: [String: String]
    }

    private struct File: Decodable {
        let categories: [Category]
    }

    static let shared = Phrasebook()

    let categories: [Category]

    init(bundle: Bundle = .main) {
        guard let url = bundle.url(forResource: "StarterPhrases", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data)
        else {
            categories = []
            return
        }
        categories = file.categories
    }

    func translate(_ text: String, from source: Language, to target: Language) -> String? {
        let wanted = Self.comparable(text)
        guard !wanted.isEmpty else { return nil }
        for phrase in categories.flatMap(\.phrases) {
            guard let original = phrase.text[source.code], let translation = phrase.text[target.code] else { continue }
            if Self.comparable(original) == wanted { return translation }
        }
        return nil
    }

    /// Ignores capitals, punctuation and the dots of the Russian "ё", which are often left out.
    private static func comparable(_ text: String) -> String {
        text.normalizedForComparison.replacingOccurrences(of: "ё", with: "е")
    }

    static func title(for category: String) -> String {
        switch category {
        case "basics": String(localized: "Basics")
        case "talk": String(localized: "Getting to know each other")
        case "travel": String(localized: "On the way")
        case "food": String(localized: "Food and drink")
        case "shopping": String(localized: "Shopping")
        case "health": String(localized: "Doctor and pharmacy")
        case "emergency": String(localized: "Emergency")
        case "office": String(localized: "Authorities")
        case "home": String(localized: "Home and hotel")
        default: category
        }
    }
}
