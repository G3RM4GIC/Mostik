import Foundation
import NaturalLanguage

/// Decides which language was spoken.
///
/// iOS needs to know the language before it recognises speech. For automatic detection the app
/// therefore listens with two recognisers at once and compares their results here.
/// The recogniser for the wrong language is less certain, understands fewer words
/// and produces sentences that make less sense.
enum LanguageArbiter {
    struct Candidate: Equatable {
        var language: Language
        var text: String
        var confidence: Double?
    }

    struct Decision: Equatable {
        var winner: Candidate
        /// The result of the other language, kept so that a wrong guess can be fixed with one tap.
        var runnerUp: Candidate?
    }

    /// - Parameter current: The language shown right now. It gets a small bonus,
    ///   so that the display does not jump between two similar scores.
    static func decide(_ candidates: [Candidate], current: Language?) -> Decision? {
        let usable = candidates.filter { !$0.text.trimmed.isEmpty }
        guard let first = usable.first else { return nil }
        guard usable.count > 1 else { return Decision(winner: first, runnerUp: nil) }

        let total = usable.reduce(0) { $0 + letterCount($1.text) }
        let ranked = usable
            .map { candidate -> (candidate: Candidate, score: Double) in
                let bonus = candidate.language == current ? 0.05 : 0
                return (candidate, score(candidate, totalLetters: total) + bonus)
            }
            .sorted { $0.score > $1.score }
        return Decision(winner: ranked[0].candidate, runnerUp: ranked[1].candidate)
    }

    static func score(_ candidate: Candidate, totalLetters: Int) -> Double {
        let certainty = candidate.confidence ?? 0.5
        let share = Double(letterCount(candidate.text)) / Double(max(1, totalLetters))
        return 0.5 * certainty + 0.25 * share + 0.25 * plausibility(of: candidate.text, in: candidate.language)
    }

    /// How much a text looks like a sentence of this language, from 0 to 1.
    static func plausibility(of text: String, in language: Language) -> Double {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 5)
        return hypotheses[NLLanguage(rawValue: language.id)] ?? hypotheses[NLLanguage(rawValue: language.code)] ?? 0
    }

    private static func letterCount(_ text: String) -> Int {
        text.reduce(0) { $0 + ($1.isLetter ? 1 : 0) }
    }
}
