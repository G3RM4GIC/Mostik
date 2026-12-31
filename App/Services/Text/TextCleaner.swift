import Foundation
import NaturalLanguage

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Lowercase without punctuation and double spaces, for comparing sentences.
    var normalizedForComparison: String {
        lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Replaces every match of a regular expression. An invalid pattern changes nothing.
    func replacing(pattern: String, with template: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return self }
        let range = NSRange(startIndex..., in: self)
        return expression.stringByReplacingMatches(in: self, range: range, withTemplate: template)
    }
}

/// Tidies up recognised speech: removes "äh" and "ähm", completes punctuation
/// and splits longer speech into sentences.
enum TextCleaner {

    /// HOW TO ADD FILLER WORDS
    /// Each entry is a regular expression that matches whole words of one language.
    /// Words with a meaning, such as German "also", stay in the text on purpose.
    static let fillerPatterns: [String: String] = [
        "de": "ä+h+m*|ö+h+m*|e+hm+|u+hm+|h+m+|m+h+m*|m{2,}",
        "ru": "э+(?:-э+)*|э+м+|х+м+|г+м+|м{2,}(?:-м+)*",
        "uk": "е+(?:-е+)+|е+м+|х+м+|г+м+|м{2,}",
        "en": "u+h+m*|u+m+|e+rm+|h+m+|m{2,}",
        "fr": "e+u+h+|h+u+m+|h+m+",
        "es": "e+h+|e+m{2,}|h+m+|m{2,}",
        "it": "e+hm+|u+hm+|m{2,}",
        "pl": "y{2,}|e{2,}|h+m+|m{2,}",
        "tr": "ı{2,}|e{2,}|h+m+",
        "nl": "e+hm*|u+hm*|h+m+"
    ]

    static func clean(_ text: String, language: Language, removingFillers: Bool) -> String {
        var result = text.trimmed
        guard !result.isEmpty else { return "" }
        if removingFillers { result = removeFillers(from: result, language: language) }
        return result
    }

    static func removeFillers(from text: String, language: Language) -> String {
        guard let words = fillerPatterns[language.code] else { return text }
        let startedUppercase = text.first?.isUppercase ?? false
        var result = text
            // "Ich, äh, glaube" loses both commas, "Ähm, ja" loses the one behind.
            .replacing(pattern: ",\\s*(?:\(words))\\s*[,…]\\s*", with: " ")
            .replacing(pattern: "(?<![\\p{L}\\p{N}-])(?:\(words))(?![\\p{L}\\p{N}-])\\s*[,…]?", with: "")
            .replacing(pattern: "\\s+([,.;:!?…])", with: "$1")
            .replacing(pattern: "([,;:])(?:\\s*[,;:])+", with: "$1")
            .replacing(pattern: "[,;:]+([.!?…])", with: "$1")
            .replacing(pattern: "^[\\s,.;:…–-]+", with: "")
            .replacing(pattern: "\\s{2,}", with: " ")
            .trimmed
        if startedUppercase, let first = result.first, first.isLowercase {
            result = String(first).uppercased() + String(result.dropFirst())
        }
        return result
    }

    /// Splits text into sentences. Very short pieces stay together,
    /// because "Ja. Genau." translates better as one unit.
    static func sentences(in text: String, language: Language, joinsShortOnes: Bool = true) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.setLanguage(NLLanguage(rawValue: language.id))
        var pieces: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range]).trimmed
            if !sentence.isEmpty { pieces.append(sentence) }
            return true
        }
        guard joinsShortOnes, pieces.count > 1, language.usesSpaces else { return pieces }

        var joined: [String] = []
        for piece in pieces {
            if let previous = joined.last, wordCount(previous) < 3 || wordCount(piece) < 2 {
                joined[joined.count - 1] = previous + " " + piece
            } else {
                joined.append(piece)
            }
        }
        return joined
    }

    /// Adds a question mark or full stop if the recogniser left the sentence open.
    static func completePunctuation(of text: String, language: Language) -> String {
        guard let last = text.last, last.isLetter || last.isNumber, language.usesSpaces else { return text }
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        return text + (soundsLikeQuestion(words, language: language) ? "?" : ".")
    }

    private static func soundsLikeQuestion(_ words: [String], language: Language) -> Bool {
        guard let first = words.first else { return false }
        if questionWords[language.code]?.contains(first) == true { return true }
        if language.code == "ru", words.contains("ли") { return true }
        // "Kannst du …" and "Can you …": a helping verb followed by a pronoun.
        guard words.count > 1, let verbs = openingVerbs[language.code] else { return false }
        return verbs.contains(first) && pronouns[language.code]?.contains(words[1]) == true
    }

    static func wordCount(_ text: String) -> Int {
        text.split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "'" }.count
    }

    private static let questionWords: [String: Set<String>] = [
        "de": ["wer", "wen", "wem", "wessen", "was", "wann", "wo", "wohin", "woher", "warum", "wieso", "weshalb",
               "wie", "welche", "welcher", "welches", "welchen", "wieviel", "womit", "wofür"],
        "ru": ["кто", "кого", "кому", "что", "когда", "где", "куда", "откуда", "почему", "зачем", "как",
               "какой", "какая", "какое", "какие", "сколько", "чей", "чья", "разве", "неужели"],
        "uk": ["хто", "що", "коли", "де", "куди", "звідки", "чому", "навіщо", "як", "який", "яка", "яке", "які", "скільки", "чи"],
        "en": ["who", "whom", "whose", "what", "when", "where", "why", "how", "which"]
    ]

    private static let openingVerbs: [String: Set<String>] = [
        "de": ["kann", "kannst", "können", "könnt", "könnte", "könntest", "könnten", "hast", "haben", "habt", "hat",
               "bin", "bist", "ist", "sind", "seid", "war", "waren", "will", "willst", "wollen", "möchtest", "möchten",
               "darf", "darfst", "dürfen", "soll", "sollst", "sollen", "muss", "musst", "müssen", "gibt", "wird",
               "wirst", "werden", "würdest", "würden", "weißt", "wissen", "sprichst", "sprechen"],
        "en": ["is", "are", "am", "do", "does", "did", "can", "could", "will", "would", "should", "have", "has",
               "may", "was", "were"]
    ]

    private static let pronouns: [String: Set<String>] = [
        "de": ["ich", "du", "er", "sie", "es", "wir", "ihr", "man", "das", "der", "die", "jemand"],
        "en": ["i", "you", "he", "she", "it", "we", "they", "there", "this", "that", "anyone"]
    ]
}
