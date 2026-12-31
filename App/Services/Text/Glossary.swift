import Foundation
import NaturalLanguage

/// A term with a fixed translation, or a term that stays as it is.
struct GlossaryRule: Equatable, Sendable {
    var term: String
    /// nil means: do not translate.
    var replacement: String?

    var output: String { replacement ?? term }
}

/// A piece of text. Protected pieces must appear unchanged in the translation.
struct TextSegment: Equatable, Sendable {
    var text: String
    var isProtected = false
}

enum GlossaryMatcher {

    /// Finds glossary terms and puts the wanted wording in their place.
    static func segments(of text: String, applying rules: [GlossaryRule], language: Language) -> (segments: [TextSegment], used: [GlossaryRule]) {
        var matches: [(range: Range<String.Index>, rule: GlossaryRule)] = []

        // Longer terms first, so that "Deutsche Bahn" wins over "Bahn".
        for rule in rules.sorted(by: { $0.term.count > $1.term.count }) {
            let term = rule.term.trimmed
            guard !term.isEmpty else { continue }
            // German adds endings such as "des Kinderwagens".
            let endings = language.code == "de" && term.count >= 4 ? "(?:e?s|e?n)?" : ""
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: term) + endings + "(?![\\p{L}\\p{N}])"
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text),
                      !matches.contains(where: { $0.range.overlaps(range) }) else { continue }
                matches.append((range, rule))
            }
        }
        guard !matches.isEmpty else { return ([TextSegment(text: text)], []) }

        var segments: [TextSegment] = []
        var position = text.startIndex
        for match in matches.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if position < match.range.lowerBound {
                segments.append(TextSegment(text: String(text[position..<match.range.lowerBound])))
            }
            let wording = match.rule.replacement ?? String(text[match.range])
            segments.append(TextSegment(text: wording, isProtected: true))
            position = match.range.upperBound
        }
        if position < text.endIndex {
            segments.append(TextSegment(text: String(text[position...])))
        }

        var used: [GlossaryRule] = []
        for match in matches where !used.contains(match.rule) { used.append(match.rule) }
        return (segments, used)
    }

    /// True if the term appears in the text, also with a slightly different ending.
    static func contains(_ term: String, in text: String) -> Bool {
        if text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return true }
        let wanted = term.normalizedForComparison.split(separator: " ").map(String.init)
        let words = text.normalizedForComparison.split(separator: " ").map(String.init)
        guard !wanted.isEmpty else { return true }
        return wanted.allSatisfy { part in words.contains { isInflection($0, of: part) } }
    }

    /// Replaces the usual translation of a term with the wanted one. Returns nil if it cannot be found.
    static func replace(_ usual: String, with wanted: String, in text: String) -> String? {
        let usual = usual.trimmingCharacters(in: .punctuationCharacters).trimmed
        guard !usual.isEmpty else { return nil }
        if let range = text.range(of: usual, options: .caseInsensitive) {
            return text.replacingCharacters(in: range, with: wanted)
        }
        guard !usual.contains(" ") else { return nil }
        // Look for the same word with another ending.
        var result: String?
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, stop in
            guard let word, isInflection(word.lowercased(), of: usual.lowercased()) else { return }
            result = text.replacingCharacters(in: range, with: wanted)
            stop = true
        }
        return result
    }

    private static func isInflection(_ word: String, of base: String) -> Bool {
        if word == base { return true }
        let stem = base.prefix(max(3, base.count - 2))
        return base.count >= 4 && word.hasPrefix(stem) && word.count <= base.count + 3
    }
}

/// Makes sure that names stay names. Without this check "Herr Schneider" could become "Mr. Tailor".
enum NameDetector {

    static func personNames(in text: String, language: Language) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        let everything = text.startIndex..<text.endIndex
        tagger.setLanguage(NLLanguage(rawValue: language.id), range: everything)
        var names: [String] = []
        tagger.enumerateTags(
            in: everything, unit: .word, scheme: .nameType,
            options: [.omitPunctuation, .omitWhitespace, .joinNames]
        ) { tag, range in
            if tag == .personalName { names.append(String(text[range])) }
            return true
        }
        return names
    }

    /// Checks whether a name is still recognisable in the translation, in its own or the other script.
    static func survived(_ name: String, in translation: String, from source: Language, to target: Language) -> Bool {
        let words = translation.lowercased().split { !$0.isLetter }.map(String.init)
        let parts = name.split(separator: " ").map(String.init).filter { $0.count >= 3 }
        return parts.allSatisfy { part in
            let forms = [part.lowercased(), Phonetics.name(part, from: source, to: target).lowercased()]
            return words.contains { word in
                forms.contains { similarity(word, $0) >= 0.5 }
            }
        }
    }

    /// 1 for equal words, 0 for completely different ones.
    static func similarity(_ first: String, _ second: String) -> Double {
        let a = Array(first)
        let b = Array(second)
        guard !a.isEmpty, !b.isEmpty else { return a.isEmpty && b.isEmpty ? 1 : 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let substitution = diagonal + (a[i - 1] == b[j - 1] ? 0 : 1)
                diagonal = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, substitution)
            }
        }
        return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
    }
}
