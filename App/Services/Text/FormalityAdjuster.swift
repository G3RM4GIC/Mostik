import Foundation

/// Changes "du" to "Sie" and "ты" to "вы", or the other way round.
///
/// Apple's on-device translation has no setting for politeness and follows the original.
/// This class therefore adapts the finished sentence with grammar rules and word lists.
/// It handles everyday sentences well. If a sentence is too ambiguous, it stays unchanged.
/// (DeepL has a real setting for this, which the app uses when cloud translation is on.)
enum FormalityAdjuster {

    static func supports(_ language: Language) -> Bool { ["de", "ru"].contains(language.code) }

    /// - Parameter source: The original sentence. German "Sie" can also mean "they" and Russian "вы" several
    ///   people, so informal speech is only used if the original clearly addresses the listener.
    static func adjust(
        _ text: String, language: Language, to style: Formality, source: String, sourceLanguage: Language
    ) -> String {
        switch (language.code, style) {
        case ("de", .formal):
            return rewrite(text, clause: GermanFormality.makeFormal)
        case ("ru", .formal):
            return rewrite(text, clause: RussianFormality.makeFormal)
        case ("de", .informal) where addressesListener(source, language: sourceLanguage):
            return rewrite(text, clause: GermanFormality.makeInformal)
        case ("ru", .informal) where addressesListener(source, language: sourceLanguage):
            return rewrite(text, clause: RussianFormality.makeInformal)
        default:
            return text
        }
    }

    static func addressesListener(_ text: String, language: Language) -> Bool {
        let words = text.split { !$0.isLetter }.map(String.init)
        switch language.code {
        case "de":
            let informal: Set<String> = ["du", "dich", "dir", "dein", "deine", "deinen", "deinem", "deiner", "deines", "euch", "euer", "eure"]
            let formal: Set<String> = ["Sie", "Ihnen", "Ihr", "Ihre", "Ihren", "Ihrem", "Ihrer", "Ihres"]
            return words.contains { informal.contains($0.lowercased()) } || words.dropFirst().contains(where: formal.contains)
        case "ru":
            let pronouns: Set<String> = [
                "ты", "тебя", "тебе", "тобой", "твой", "твоя", "твоё", "твое", "твои", "твоего", "твоей", "твоему", "твою",
                "вы", "вас", "вам", "вами", "ваш", "ваша", "ваше", "ваши", "вашего", "вашей", "вашему", "вашу"
            ]
            return words.contains { word in
                let lower = word.lowercased()
                return pronouns.contains(lower) || lower.hasSuffix("ешь") || lower.hasSuffix("ишь")
                    || lower.hasSuffix("ёшь") || lower.hasSuffix("ете") || lower.hasSuffix("ите")
            }
        case "en":
            return words.contains { ["you", "your", "yours", "yourself"].contains($0.lowercased()) }
        default:
            return false
        }
    }

    // MARK: Sentences and clauses

    struct Word {
        var text: String
        var lower: String { text.lowercased() }
        /// Position in the list of tokens.
        let token: Int
    }

    struct Clause {
        var words: [Word]
        let startsSentence: Bool
        /// The whole sentence ends with a question mark.
        let isInQuestion: Bool
        /// The question mark follows this clause directly.
        let endsWithQuestionMark: Bool
    }

    /// Splits the text into clauses, lets the rules change their words and puts everything back together.
    /// A rule returns nil if it cannot be sure. The whole text then stays as it was.
    private static func rewrite(_ text: String, clause change: (Clause) -> Clause?) -> String {
        var tokens = tokenize(text)
        var index = 0
        var startsSentence = true

        while index < tokens.count {
            // Collect one clause up to the next punctuation mark.
            var words: [Word] = []
            var end = index
            while end < tokens.count {
                let token = tokens[end]
                if token.first?.isLetter == true {
                    words.append(Word(text: token, token: end))
                } else if token.contains(where: { ",;:.!?…–—\n()\"„“”«»".contains($0) }) {
                    break
                }
                end += 1
            }
            let remainder = tokens[min(end, tokens.count)...].joined()
            let mark = remainder.first { ".!?…\n".contains($0) }

            let endMark = end < tokens.count ? tokens[end] : ""

            if !words.isEmpty {
                let clause = Clause(
                    words: words,
                    startsSentence: startsSentence,
                    isInQuestion: mark == "?",
                    endsWithQuestionMark: endMark.contains("?")
                )
                guard let changed = change(clause) else { return text }
                for (old, new) in zip(clause.words, changed.words) where old.text != new.text {
                    tokens[old.token] = new.text
                }
            }
            if endMark.contains(where: { ".!?…\n".contains($0) }) {
                startsSentence = true
            } else if !words.isEmpty {
                startsSentence = false
            }
            index = end + 1
        }

        return tokens.joined()
            .replacing(pattern: "[ ]{2,}", with: " ")
            .replacing(pattern: " +([,.!?;:…])", with: "$1")
            .trimmed
    }

    /// Alternating words and separators. Joining the tokens gives the original text.
    private static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsWord = false
        for character in text {
            let isWord = character.isLetter || (currentIsWord && (character == "-" || character == "'" || character == "’"))
            if !current.isEmpty, isWord != currentIsWord {
                tokens.append(current)
                current = ""
            }
            current.append(character)
            currentIsWord = isWord
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// Gives a replacement the same capital or small first letter as the original word.
    static func matchCase(_ replacement: String, _ original: String) -> String {
        guard original.first?.isUppercase == true, let first = replacement.first else { return replacement }
        return String(first).uppercased() + String(replacement.dropFirst())
    }
}

// MARK: - German

private enum GermanFormality {
    typealias Clause = FormalityAdjuster.Clause

    /// Forms for "du" and the matching forms for "Sie" that do not follow the rules.
    static let verbs: [(informal: String, formal: String)] = [
        ("bist", "sind"), ("hast", "haben"), ("wirst", "werden"), ("kannst", "können"), ("willst", "wollen"),
        ("musst", "müssen"), ("sollst", "sollen"), ("darfst", "dürfen"), ("magst", "mögen"), ("weißt", "wissen"),
        ("möchtest", "möchten"), ("tust", "tun"), ("siehst", "sehen"), ("gibst", "geben"), ("nimmst", "nehmen"),
        ("sprichst", "sprechen"), ("hilfst", "helfen"), ("isst", "essen"), ("liest", "lesen"), ("fährst", "fahren"),
        ("schläfst", "schlafen"), ("läufst", "laufen"), ("trägst", "tragen"), ("triffst", "treffen"),
        ("vergisst", "vergessen"), ("wäschst", "waschen"), ("hältst", "halten"), ("lässt", "lassen"),
        ("empfiehlst", "empfehlen"), ("gefällst", "gefallen"), ("fällst", "fallen"), ("lädst", "laden"),
        ("wirfst", "werfen"), ("stirbst", "sterben"), ("brichst", "brechen"), ("rätst", "raten"),
        ("reist", "reisen"), ("warst", "waren"), ("hattest", "hatten"), ("wurdest", "wurden"),
        ("würdest", "würden"), ("könntest", "könnten"), ("solltest", "sollten"), ("müsstest", "müssten"),
        ("dürftest", "dürften"), ("wärst", "wären"), ("wärest", "wären"), ("hättest", "hätten"),
        ("wolltest", "wollten"), ("konntest", "konnten"), ("musstest", "mussten"), ("durftest", "durften"),
        ("gingst", "gingen"), ("kamst", "kamen"), ("sahst", "sahen"), ("feierst", "feiern")
    ]
    static let toFormal: [String: String] = Dictionary(verbs.map { ($0.informal, $0.formal) }) { first, _ in first }
    static let toInformal: [String: String] = Dictionary(verbs.map { ($0.formal, $0.informal) }) { first, _ in first }

    /// Commands. The regular ones follow the pattern "komm" and "kommen Sie".
    static let commands: [(informal: String, formal: String)] = [
        ("gib", "geben"), ("nimm", "nehmen"), ("sprich", "sprechen"), ("hilf", "helfen"), ("lies", "lesen"),
        ("sieh", "sehen"), ("schau", "schauen"), ("iss", "essen"), ("wirf", "werfen"), ("triff", "treffen"),
        ("vergiss", "vergessen"), ("sei", "seien"), ("hab", "haben"), ("warte", "warten"), ("öffne", "öffnen"),
        ("arbeite", "arbeiten"), ("entschuldige", "entschuldigen"), ("finde", "finden"), ("rede", "reden"),
        ("komm", "kommen"), ("geh", "gehen"), ("sag", "sagen"), ("sage", "sagen"), ("zeig", "zeigen"),
        ("zeige", "zeigen"), ("mach", "machen"), ("ruf", "rufen"), ("rufe", "rufen"), ("bring", "bringen"),
        ("setz", "setzen"), ("folg", "folgen"), ("folge", "folgen"), ("schreib", "schreiben"), ("hör", "hören"),
        ("frag", "fragen"), ("frage", "fragen"), ("bleib", "bleiben"), ("trink", "trinken"), ("fahr", "fahren"),
        ("lass", "lassen"), ("halt", "halten"), ("leg", "legen"), ("stell", "stellen"), ("nenn", "nennen"),
        ("schick", "schicken"), ("wiederhole", "wiederholen"), ("erzähl", "erzählen"), ("erklär", "erklären"), ("verzeih", "verzeihen"),
        ("versuch", "versuchen"), ("probier", "probieren"), ("such", "suchen"), ("nutze", "nutzen"),
        ("bezahl", "bezahlen"), ("zahl", "zahlen"), ("unterschreib", "unterschreiben"), ("steig", "steigen"),
        ("bieg", "biegen"), ("lauf", "laufen"), ("schließ", "schließen"), ("ruh", "ruhen"), ("atme", "atmen")
    ]
    static let commandToFormal: [String: String] = Dictionary(commands.map { ($0.informal, $0.formal) }) { first, _ in first }
    static let commandToInformal: [String: String] = Dictionary(commands.map { ($0.formal, $0.informal) }) { first, _ in first }

    static let possessives: [(informal: String, formal: String)] = [
        ("dein", "Ihr"), ("deine", "Ihre"), ("deinen", "Ihren"), ("deinem", "Ihrem"), ("deiner", "Ihrer"),
        ("deines", "Ihres"), ("deins", "Ihres")
    ]
    static let possessiveToFormal: [String: String] = Dictionary(possessives.map { ($0.informal, $0.formal) }) { first, _ in first }
    static let possessiveToInformal: [String: String] = Dictionary(possessives.map { ($0.formal, $0.informal) }) { first, _ in first }

    /// Words that end like a verb form but are something else.
    static let notVerbs: Set<String> = [
        "ist", "fast", "erst", "selbst", "sonst", "meist", "zuerst", "längst", "fest", "möglichst", "höchst",
        "ernst", "bewusst", "angst", "dienst", "kunst", "herbst", "obst", "post", "gast", "rest", "test", "lust",
        "bitte", "gerne", "gern", "morgen", "gestern", "zusammen", "wegen", "gegen", "neben", "zwischen", "einen",
        "keinen", "meinen", "seinen", "diesen", "jeden", "allen", "wen", "den", "oben", "unten", "eben", "hinten",
        "zehn", "sieben", "guten", "schönen", "ersten", "letzten", "nächsten", "außen", "innen", "extern", "modern"
    ]

    /// "Entschuldigen Sie, wo …?" starts with a command although the sentence is a question.
    static let openers: Set<String> = ["entschuldigen", "verzeihen", "hören", "sagen", "warten", "sehen"]

    static let otherSubjects: Set<String> = ["ich", "wir", "er", "es", "man", "jemand", "niemand", "wer"]

    static func formalVerb(for word: String) -> String? {
        let lower = word.lowercased()
        if let known = toFormal[lower] { return known }
        guard lower.count >= 4, !notVerbs.contains(lower) else { return nil }
        func dropping(_ count: Int, _ ending: String) -> String { String(lower.dropLast(count)) + ending }
        if lower.hasSuffix("test") { return dropping(3, "en") }                      // arbeitest, machtest
        if lower.hasSuffix("ielst") || lower.hasSuffix("ierst") { return dropping(2, "en") }   // spielst, verlierst
        if lower.hasSuffix("elst") { return dropping(2, "n") }                       // wechselst
        if lower.hasSuffix("erst") { return dropping(2, "n") }                       // änderst
        if lower.hasSuffix("est") { return dropping(3, "en") }                       // findest
        if lower.hasSuffix("sst") || lower.hasSuffix("ßt") || lower.hasSuffix("zt") { return dropping(1, "en") }
        if lower.hasSuffix("st") { return dropping(2, "en") }                        // gehst
        return nil
    }

    static func informalVerb(for word: String) -> String? {
        let lower = word.lowercased()
        if let known = toInformal[lower] { return known }
        guard lower.count >= 4, !notVerbs.contains(lower) else { return nil }
        if lower.hasSuffix("eln") || lower.hasSuffix("ern") { return String(lower.dropLast()) + "st" }
        guard lower.hasSuffix("en") else { return nil }
        let stem = String(lower.dropLast(2))
        guard let last = stem.last else { return nil }
        if "sßzx".contains(last) { return stem + "t" }                               // heißt, sitzt
        if "td".contains(last) || ["chn", "ffn", "gn", "tm", "dn"].contains(where: stem.hasSuffix) { return stem + "est" }
        return stem + "st"
    }

    // MARK: du → Sie

    static func makeFormal(_ clause: Clause) -> Clause? {
        var clause = clause
        var isReflexive = false

        if let subject = clause.words.firstIndex(where: { $0.lower == "du" }) {
            isReflexive = true
            clause.words[subject].text = "Sie"
            if let verb = verbPosition(in: clause, subject: subject, form: formalVerb) {
                let word = clause.words[verb].text
                clause.words[verb].text = FormalityAdjuster.matchCase(formalVerb(for: word) ?? word, word)
            }
        } else if clause.startsSentence, !clause.endsWithQuestionMark,
                  let position = commandPosition(in: clause),
                  let formal = commandToFormal[clause.words[position].lower] {
            isReflexive = true
            clause.words[position].text = FormalityAdjuster.matchCase(formal, clause.words[position].text) + " Sie"
        }

        for index in clause.words.indices {
            let lower = clause.words[index].lower
            if let possessive = possessiveToFormal[lower] {
                clause.words[index].text = possessive
            } else if lower == "dich" {
                clause.words[index].text = isReflexive ? "sich" : "Sie"
            } else if lower == "dir" {
                clause.words[index].text = isReflexive ? "sich" : "Ihnen"
            }
        }
        return clause
    }

    // MARK: Sie → du

    static func makeInformal(_ clause: Clause) -> Clause? {
        var clause = clause
        let hasOtherSubject = clause.words.contains { otherSubjects.contains($0.lower) }
        // Written small, "sie" means she or they, except at the very beginning.
        let positions = clause.words.indices.filter { clause.words[$0].text == "Sie" }
        var isSubject = false

        if let subject = positions.first {
            if hasOtherSubject {
                clause.words[subject].text = "dich"                                  // Ich verstehe Sie.
            } else {
                isSubject = true
                if let command = command(before: subject, in: clause) {
                    clause.words[subject - 1].text = FormalityAdjuster.matchCase(command, clause.words[subject - 1].text)
                    clause.words[subject].text = ""
                } else {
                    guard let verb = verbPosition(in: clause, subject: subject, form: informalVerb) else { return nil }
                    let word = clause.words[verb].text
                    clause.words[verb].text = FormalityAdjuster.matchCase(informalVerb(for: word) ?? word, word)
                    clause.words[subject].text = subject == 0 && clause.startsSentence ? "Du" : "du"
                }
            }
            for position in positions.dropFirst() { clause.words[position].text = "dich" }
        }

        for index in clause.words.indices {
            let word = clause.words[index].text
            let isFirst = index == 0 && clause.startsSentence
            if word == "Ihnen" {
                clause.words[index].text = isFirst ? "Dir" : "dir"
            } else if word == "sich", isSubject {
                clause.words[index].text = "dich"
            } else if let possessive = possessiveToInformal[word] {
                clause.words[index].text = isFirst ? FormalityAdjuster.matchCase(possessive, "X") : possessive
            }
        }
        return clause
    }

    // MARK: Finding the verb

    /// The verb stands next to its subject, or at the end of the clause ("wenn du morgen kommst").
    private static func verbPosition(in clause: Clause, subject: Int, form: (String) -> String?) -> Int? {
        let words = clause.words
        func isVerb(_ index: Int) -> Bool {
            guard words.indices.contains(index) else { return false }
            let word = words[index].text
            // Nouns are capitalised in German; only the first word of a sentence may be a verb with a capital.
            guard word.first?.isLowercase == true || (index == 0 && clause.startsSentence) else { return false }
            return form(word) != nil
        }
        if isVerb(subject - 1) { return subject - 1 }
        if isVerb(subject + 1) { return subject + 1 }
        if let last = words.indices.last, last != subject, isVerb(last) { return last }
        return words.indices.first { $0 != subject && isVerb($0) }
    }

    /// The informal command for "Kommen Sie" or "Bitte kommen Sie", or nil if this is no command.
    private static func command(before subject: Int, in clause: Clause) -> String? {
        guard clause.startsSentence, subject == 1 || (subject == 2 && clause.words[0].lower == "bitte") else { return nil }
        let verb = clause.words[subject - 1].lower
        if clause.isInQuestion {
            guard openers.contains(verb), clause.words.count == subject + 1 else { return nil }
        }
        return commandToInformal[verb]
    }

    private static func commandPosition(in clause: Clause) -> Int? {
        if commandToFormal[clause.words[0].lower] != nil { return 0 }
        if clause.words.count > 1, clause.words[0].lower == "bitte", commandToFormal[clause.words[1].lower] != nil { return 1 }
        return nil
    }
}

// MARK: - Russian

private enum RussianFormality {
    typealias Clause = FormalityAdjuster.Clause

    static let pronouns: [(informal: String, formal: String)] = [
        ("ты", "вы"), ("тебя", "вас"), ("тебе", "вам"), ("тобой", "вами"), ("твой", "ваш"), ("твоя", "ваша"),
        ("твоё", "ваше"), ("твое", "ваше"), ("твои", "ваши"), ("твоего", "вашего"), ("твоей", "вашей"),
        ("твоему", "вашему"), ("твоим", "вашим"), ("твоём", "вашем"), ("твоем", "вашем"), ("твою", "вашу"),
        ("твоих", "ваших"), ("твоими", "вашими")
    ]
    static let pronounToFormal: [String: String] = Dictionary(pronouns.map { ($0.informal, $0.formal) }) { first, _ in first }
    static let pronounToInformal: [String: String] = Dictionary(pronouns.map { ($0.formal, $0.informal) }) { first, _ in first }

    /// Verbs that change more than their ending.
    static let verbs: [(informal: String, formal: String)] = [
        ("хочешь", "хотите"), ("ешь", "едите"), ("дашь", "дадите"), ("отдашь", "отдадите"), ("продашь", "продадите"),
        ("передашь", "передадите"), ("создашь", "создадите"), ("съешь", "съедите"), ("захочешь", "захотите")
    ]
    static let verbToFormal: [String: String] = Dictionary(verbs.map { ($0.informal, $0.formal) }) { first, _ in first }
    static let verbToInformal: [String: String] = Dictionary(verbs.map { ($0.formal, $0.informal) }) { first, _ in first }

    static let commands: [(informal: String, formal: String)] = [
        ("скажи", "скажите"), ("покажи", "покажите"), ("дай", "дайте"), ("помоги", "помогите"), ("подожди", "подождите"),
        ("иди", "идите"), ("смотри", "смотрите"), ("посмотри", "посмотрите"), ("слушай", "слушайте"),
        ("послушай", "послушайте"), ("приходи", "приходите"), ("позвони", "позвоните"), ("возьми", "возьмите"),
        ("говори", "говорите"), ("повтори", "повторите"), ("напиши", "напишите"), ("пиши", "пишите"),
        ("извини", "извините"), ("прости", "простите"), ("садись", "садитесь"), ("заходи", "заходите"),
        ("проходи", "проходите"), ("входи", "входите"), ("здравствуй", "здравствуйте"), ("открой", "откройте"),
        ("закрой", "закройте"), ("принеси", "принесите"), ("будь", "будьте"), ("жди", "ждите"), ("пойми", "поймите"),
        ("передай", "передайте"), ("пришли", "пришлите"), ("отправь", "отправьте"), ("попробуй", "попробуйте"),
        ("объясни", "объясните"), ("расскажи", "расскажите"), ("звони", "звоните"), ("беспокойся", "беспокойтесь"),
        ("волнуйся", "волнуйтесь"), ("забудь", "забудьте"), ("поверни", "поверните"), ("подпиши", "подпишите")
    ]
    static let commandToFormal: [String: String] = Dictionary(commands.map { ($0.informal, $0.formal) }) { first, _ in first }
    static let commandToInformal: [String: String] = Dictionary(commands.map { ($0.formal, $0.informal) }) { first, _ in first }

    /// Short adjectives, which take the plural after "вы".
    static let adjectives: [String: String] = [
        "готов": "готовы", "готова": "готовы", "рад": "рады", "рада": "рады", "должен": "должны", "должна": "должны",
        "согласен": "согласны", "согласна": "согласны", "уверен": "уверены", "уверена": "уверены",
        "прав": "правы", "права": "правы", "занят": "заняты", "занята": "заняты", "свободен": "свободны",
        "свободна": "свободны", "голоден": "голодны", "голодна": "голодны", "знаком": "знакомы", "знакома": "знакомы",
        "болен": "больны", "больна": "больны", "здоров": "здоровы", "здорова": "здоровы", "женат": "женаты",
        "нужен": "нужны", "нужна": "нужны", "сам": "сами", "сама": "сами"
    ]

    /// Words that end like "you" forms but are something else.
    static let notInformalVerbs: Set<String> = ["лишь", "тишь", "брешь", "плешь"]
    /// After these words follows a noun, as in "в интернете".
    static let prepositions: Set<String> = ["в", "во", "на", "о", "об", "при", "по", "к", "из"]
    static let questionWords: Set<String> = [
        "как", "где", "что", "куда", "когда", "почему", "зачем", "сколько", "откуда", "кого", "кому", "чего",
        "не", "а", "и", "ну", "какой", "какую", "какие"
    ]

    static func formalVerb(for word: String) -> String? {
        let lower = word.lowercased()
        if let known = verbToFormal[lower] { return known }
        guard !notInformalVerbs.contains(lower) else { return nil }
        for (ending, replacement) in [("шься", "тесь"), ("шь", "те")] where lower.hasSuffix(ending) {
            let stem = lower.dropLast(ending.count)
            guard stem.count >= 2, let vowel = stem.last, "еёи".contains(vowel) else { return nil }
            return String(stem) + replacement
        }
        return nil
    }

    static func informalVerb(for word: String) -> String? {
        let lower = word.lowercased()
        if let known = verbToInformal[lower] { return known }
        for (ending, replacement) in [("тесь", "шься"), ("те", "шь")] where lower.hasSuffix(ending) {
            let stem = lower.dropLast(ending.count)
            guard stem.count >= 2, let vowel = stem.last, "еёи".contains(vowel) else { return nil }
            return String(stem) + replacement
        }
        return nil
    }

    /// "сказал" and "сказала" become "сказали".
    static func pluralPast(of word: String) -> String? {
        let lower = word.lowercased()
        let irregular = ["шёл": "шли", "шел": "шли", "мог": "могли", "помог": "помогли", "смог": "смогли", "привык": "привыкли"]
        if let known = irregular[lower] { return known }
        guard lower.count >= 3 else { return nil }
        func dropping(_ count: Int, _ ending: String) -> String { String(lower.dropLast(count)) + ending }
        if lower.hasSuffix("шёл") || lower.hasSuffix("шел") { return dropping(2, "ли") }
        if lower.hasSuffix("лся") { return dropping(3, "лись") }
        if lower.hasSuffix("лась") { return dropping(4, "лись") }
        if lower.hasSuffix("ла") { return dropping(2, "ли") }
        if lower.hasSuffix("л") { return dropping(1, "ли") }
        return nil
    }

    static let particles: Set<String> = ["не", "уже", "ещё", "еще", "бы", "же", "тоже", "сегодня", "вчера", "когда-нибудь", "там", "тут", "так", "это", "всё", "все"]

    // MARK: ты → вы

    static func makeFormal(_ clause: Clause) -> Clause? {
        var clause = clause
        let subject = clause.words.firstIndex { $0.lower == "ты" }

        for index in clause.words.indices {
            let word = clause.words[index].text
            let lower = word.lowercased()
            if let pronoun = pronounToFormal[lower] {
                clause.words[index].text = FormalityAdjuster.matchCase(pronoun, word)
            } else if let verb = formalVerb(for: word) {
                clause.words[index].text = FormalityAdjuster.matchCase(verb, word)
            } else if subject != nil, let adjective = adjectives[lower] {
                clause.words[index].text = FormalityAdjuster.matchCase(adjective, word)
            } else if subject == nil, isCommandPosition(index, in: clause), let command = commandToFormal[lower] {
                clause.words[index].text = FormalityAdjuster.matchCase(command, word)
            }
        }

        // Past tense: the verb stands right behind "ты", perhaps after a small word such as "не".
        if let subject {
            var index = subject + 1
            while index < clause.words.count, particles.contains(clause.words[index].lower) { index += 1 }
            if index < clause.words.count, let past = pluralPast(of: clause.words[index].text) {
                clause.words[index].text = FormalityAdjuster.matchCase(past, clause.words[index].text)
            }
        }
        return clause
    }

    // MARK: вы → ты

    static func makeInformal(_ clause: Clause) -> Clause? {
        var clause = clause
        let subject = clause.words.firstIndex { $0.lower == "вы" }

        if let subject {
            // Past tense and adjectives need to know whether the listener is a man or a woman.
            let plurals = Set(adjectives.values)
            if clause.words.contains(where: { plurals.contains($0.lower) }) { return nil }
            var index = subject + 1
            while index < clause.words.count, particles.contains(clause.words[index].lower) { index += 1 }
            if index < clause.words.count {
                let word = clause.words[index].lower
                if word != "ли", word.hasSuffix("ли") || word.hasSuffix("лись") { return nil }
            }
        }

        let verb = verbPosition(in: clause, subject: subject)
        for index in clause.words.indices {
            let word = clause.words[index].text
            let lower = word.lowercased()
            if let pronoun = pronounToInformal[lower] {
                clause.words[index].text = FormalityAdjuster.matchCase(pronoun, word)
            } else if subject == nil, !clause.endsWithQuestionMark, isCommandPosition(index, in: clause),
                      let command = commandToInformal[lower] {
                clause.words[index].text = FormalityAdjuster.matchCase(command, word)
            } else if index == verb, let informal = informalVerb(for: word) {
                clause.words[index].text = FormalityAdjuster.matchCase(informal, word)
            }
        }
        return clause
    }

    /// Finds the verb that belongs to "вы". Without "вы", only questions such as "Говорите по-немецки?" have one.
    private static func verbPosition(in clause: Clause, subject: Int?) -> Int? {
        let words = clause.words
        func isVerb(_ index: Int) -> Bool {
            guard words.indices.contains(index), informalVerb(for: words[index].text) != nil else { return false }
            return index == 0 || !prepositions.contains(words[index - 1].lower)
        }
        if let subject {
            for index in (subject + 1)..<max(subject + 1, min(subject + 5, words.count)) where isVerb(index) { return index }
            return isVerb(subject - 1) ? subject - 1 : nil
        }
        guard clause.isInQuestion else { return nil }
        for index in words.indices {
            if isVerb(index) { return index }
            if !questionWords.contains(words[index].lower) { return nil }
        }
        return nil
    }

    /// Commands stand first, or after words such as "пожалуйста" and "не".
    private static func isCommandPosition(_ index: Int, in clause: Clause) -> Bool {
        let introductions: Set<String> = ["пожалуйста", "не", "ну", "да", "и", "а"]
        return clause.words[..<index].allSatisfy { introductions.contains($0.lower) }
    }
}
