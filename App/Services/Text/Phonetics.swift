import Foundation

/// Writes foreign words so that the reader can pronounce them.
///
/// Russian for German readers: "Добрый день" becomes "Dobryj djen".
/// German for Russian readers: "Guten Tag" becomes "Гутен таг".
/// All other scripts use the transliteration that is built into iOS.
enum Phonetics {

    /// Returns nil when reader and text share a script, so no help is needed.
    static func reading(of text: String, in language: Language, for reader: Language) -> String? {
        guard !text.trimmed.isEmpty, language.id != reader.id else { return nil }
        if language.usesCyrillic {
            guard !reader.usesCyrillic else { return nil }
            return latin(fromCyrillic: text, language: language.code, isGermanReader: reader.code == "de")
        }
        if language.usesLatin {
            guard reader.usesCyrillic, language.code == "de" else { return nil }
            return cyrillic(fromGerman: text)
        }
        return text.applyingTransform(.toLatin, reverse: false)
    }

    /// Writes a personal name in the script of the target language, for example "Schneider" as "Шнайдер".
    static func name(_ name: String, from source: Language, to target: Language) -> String {
        if source.usesCyrillic, target.usesLatin {
            return latin(fromCyrillic: name, language: source.code, isGermanReader: target.code == "de")
        }
        if source.usesLatin, target.usesCyrillic {
            if source.code == "de" { return cyrillic(fromGerman: name) }
            return name.applyingTransform(.latinToCyrillic, reverse: false) ?? name
        }
        return name
    }

    // MARK: Cyrillic → Latin

    private static let germanLetters: [Character: String] = [
        "а": "a", "б": "b", "в": "w", "г": "g", "д": "d", "ж": "sch", "з": "s", "и": "i", "й": "j",
        "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t",
        "у": "u", "ф": "f", "х": "ch", "ц": "z", "ч": "tsch", "ш": "sch", "щ": "schtsch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "ju", "я": "ja",
        "і": "i", "ї": "ji", "є": "je", "ґ": "g"
    ]

    private static let englishLetters: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "ж": "zh", "з": "z", "и": "i", "й": "y",
        "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t",
        "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
        "і": "i", "ї": "yi", "є": "ye", "ґ": "g"
    ]

    /// Common Russian words that are not pronounced as written.
    private static let spokenForms: [String: String] = [
        "что": "што", "чтобы": "штобы", "конечно": "конешно", "сегодня": "севодня", "его": "ево",
        "здравствуйте": "здраствуйте", "здравствуй": "здраствуй", "пожалуйста": "пожалуста",
        "солнце": "сонце", "скучно": "скушно", "ничего": "ничево", "чего": "чево", "кого": "ково",
        "мягкий": "мяхкий", "лёгкий": "лёхкий", "счастье": "щастье"
    ]

    /// Words on -ого that really are pronounced with a "g".
    private static let hardG: Set<String> = ["много", "немного", "строго", "дорого", "недорого", "убого", "лого"]

    static func latin(fromCyrillic text: String, language: String, isGermanReader: Bool) -> String {
        mapWords(of: text) { word in
            guard language == "ru" else {
                return latinWord(Array(word), language: language, isGermanReader: isGermanReader)
            }
            let lower = word.lowercased()
            var letters = Array(spokenForms[lower].map { matchCase(of: word, in: $0) } ?? word)
            // The endings -ого and -его are spoken "-owo" and "-ewo".
            if letters.count > 3, !hardG.contains(lower), lower.hasSuffix("ого") || lower.hasSuffix("его") {
                letters[letters.count - 2] = "в"
            }
            return latinWord(letters, language: language, isGermanReader: isGermanReader)
        }
    }

    private static func latinWord(_ letters: [Character], language: String, isGermanReader: Bool) -> String {
        var table = isGermanReader ? germanLetters : englishLetters
        if language == "uk" { table.merge(["г": "h", "и": "y", "е": "e"]) { _, ukrainian in ukrainian } }
        let glide = isGermanReader ? "j" : "y"
        let vowels: Set<Character> = ["а", "е", "ё", "и", "о", "у", "ы", "э", "ю", "я", "і", "ї", "є"]
        let hardConsonants: Set<Character> = ["ж", "ш", "ц"]
        let hissing: Set<Character> = ["ж", "ш", "щ", "ч"]
        var result = ""

        for (index, letter) in letters.enumerated() {
            let lower = Character(letter.lowercased())
            let previous = index > 0 ? Character(letters[index - 1].lowercased()) : nil
            let next = index + 1 < letters.count ? Character(letters[index + 1].lowercased()) : nil
            var piece: String

            switch lower {
            case "е" where language != "uk":
                piece = previous.map(hardConsonants.contains) == true ? "e" : glide + "e"
            case "ё":
                piece = previous.map(hissing.contains) == true ? "o" : glide + "o"
            case "с" where isGermanReader:
                // A single s between vowels would sound soft in German.
                let isBetweenVowels = previous.map(vowels.contains) == true && next.map(vowels.contains) == true
                piece = isBetweenVowels ? "ss" : "s"
            case "ь", "ъ":
                piece = next == "и" || next == "о" ? glide : ""
            default:
                piece = table[lower] ?? String(letter)
            }

            if letter.isUppercase, let first = piece.first {
                piece = String(first).uppercased() + String(piece.dropFirst())
            }
            result += piece
        }
        return result
    }

    // MARK: German → Cyrillic

    /// Groups of letters that form one sound, longest first.
    private static let germanSounds: [(letters: String, sound: String)] = [
        ("tzsch", "ч"), ("tsch", "ч"), ("sch", "ш"), ("chs", "кс"), ("ch", "х"), ("ph", "ф"), ("th", "т"),
        ("rh", "р"), ("qu", "кв"), ("tz", "ц"), ("ß", "с"), ("äu", "ой"), ("eu", "ой"), ("ei", "ай"), ("ey", "ай"),
        ("ai", "ай"), ("ay", "ай"), ("ie", "и"), ("oe", "ё"), ("ja", "я"), ("jä", "е"), ("je", "е"),
        ("jo", "йо"), ("jö", "йо"), ("ju", "ю"), ("jü", "ю")
    ]

    private static let germanSingles: [Character: String] = [
        "a": "а", "b": "б", "c": "к", "d": "д", "f": "ф", "g": "г", "i": "и", "j": "й", "k": "к", "m": "м",
        "n": "н", "o": "о", "p": "п", "q": "к", "r": "р", "t": "т", "u": "у", "v": "ф", "w": "в", "x": "кс",
        "y": "и", "z": "ц"
    ]

    static func cyrillic(fromGerman text: String) -> String {
        mapWords(of: text) { word in
            let result = cyrillicWord(Array(word.lowercased()))
            guard let first = word.first, first.isUppercase, let start = result.first else { return result }
            return String(start).uppercased() + String(result.dropFirst())
        }
    }

    private static func cyrillicWord(_ letters: [Character]) -> String {
        let vowels: Set<Character> = ["a", "e", "i", "o", "u", "y", "ä", "ö", "ü"]
        var result = ""
        var index = 0

        while index < letters.count {
            let rest = letters.count - index
            let letter = letters[index]
            let previous = index > 0 ? letters[index - 1] : nil
            let next = rest > 1 ? letters[index + 1] : nil
            let nextIsVowel = next.map(vowels.contains) == true
            let previousIsVowel = previous.map(vowels.contains) == true

            // "St" and "Sp" at the beginning are spoken "Scht" and "Schp".
            if index == 0, letter == "s", next == "t" || next == "p" {
                result += "ш"
                index += 1
                continue
            }
            if letter == "c", next == "k" {
                let followedByVowel = rest > 2 && vowels.contains(letters[index + 2])
                result += previousIsVowel && followedByVowel ? "кк" : "к"
                index += 2
                continue
            }
            // In "Bauer" the letters u and e belong to different syllables.
            if let match = germanSounds.first(where: { sound in
                let pattern = Array(sound.letters)
                return rest >= pattern.count && Array(letters[index..<(index + pattern.count)]) == pattern
            }) {
                result += match.sound
                index += match.letters.count
                continue
            }

            switch letter {
            case "e":
                result += index == 0 || (previousIsVowel && result.last != "й") ? "э" : "е"
            case "ä":
                result += index == 0 ? "э" : "е"
            case "ö":
                result += index == 0 ? "э" : "ё"
            case "ü":
                result += index == 0 ? "и" : "ю"
            case "h":
                // After a vowel the h only makes it longer.
                if !previousIsVowel { result += "х" }
            case "s":
                result += nextIsVowel && previous != "s" ? "з" : "с"
            case "l":
                if next == "l" {
                    let followedByVowel = rest > 2 && vowels.contains(letters[index + 2])
                    result += followedByVowel ? "лл" : "лль"
                    index += 1
                } else {
                    result += nextIsVowel ? "л" : "ль"
                }
            case "a" where previous == "i" && rest == 1:
                result += "я"                       // Julia, Maria
            default:
                result += germanSingles[letter] ?? String(letter)
            }
            index += 1
        }
        return result
    }

    // MARK: Helpers

    /// Applies a change to every word and leaves spaces and punctuation alone.
    private static func mapWords(of text: String, _ transform: (String) -> String) -> String {
        var result = ""
        var word = ""
        for character in text {
            if character.isLetter {
                word.append(character)
            } else {
                if !word.isEmpty { result += transform(word) }
                word = ""
                result.append(character)
            }
        }
        if !word.isEmpty { result += transform(word) }
        return result
    }

    private static func matchCase(of model: String, in text: String) -> String {
        guard model.first?.isUppercase == true, let first = text.first else { return text }
        return String(first).uppercased() + String(text.dropFirst())
    }
}
