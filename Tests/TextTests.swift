import XCTest
@testable import Mostik

final class TextCleanerTests: XCTestCase {

    func testFillerWordsDisappear() {
        let examples: [(Language, String, String)] = [
            (.german, "Ich, äh, glaube schon.", "Ich glaube schon."),
            (.german, "Das ist äh sehr schön.", "Das ist sehr schön."),
            (.german, "Ähm, das ist richtig.", "Das ist richtig."),
            (.german, "Hamm liegt in Westfalen.", "Hamm liegt in Westfalen."),
            (.russian, "Это хм интересно.", "Это интересно."),
            (.english, "Um, I think uh it is fine.", "I think it is fine.")
        ]
        for (language, spoken, expected) in examples {
            XCTAssertEqual(TextCleaner.clean(spoken, language: language, removingFillers: true), expected)
        }
    }

    func testFillerWordsStayWhenSwitchedOff() {
        XCTAssertEqual(TextCleaner.clean("Ähm, ja.", language: .german, removingFillers: false), "Ähm, ja.")
    }

    func testPunctuationIsCompleted() {
        XCTAssertEqual(TextCleaner.completePunctuation(of: "Wo ist der Bahnhof", language: .german), "Wo ist der Bahnhof?")
        XCTAssertEqual(TextCleaner.completePunctuation(of: "Kannst du mir helfen", language: .german), "Kannst du mir helfen?")
        XCTAssertEqual(TextCleaner.completePunctuation(of: "Ich komme morgen", language: .german), "Ich komme morgen.")
        XCTAssertEqual(TextCleaner.completePunctuation(of: "Знаете ли вы", language: .russian), "Знаете ли вы?")
        XCTAssertEqual(TextCleaner.completePunctuation(of: "Fertig!", language: .german), "Fertig!")
    }

    func testSentencesAreSplitButShortOnesStayTogether() {
        let sentences = TextCleaner.sentences(in: "Ich komme morgen Abend. Bringst du bitte Brot mit?", language: .german)
        XCTAssertEqual(sentences.count, 2)
        XCTAssertEqual(TextCleaner.sentences(in: "Ja. Genau.", language: .german).count, 1)
    }
}

final class SpeechTextTests: XCTestCase {

    func testJoiningAddsSpacesOnlyWhereNeeded() {
        XCTAssertEqual(SpeechText.join("Guten", "Tag"), "Guten Tag")
        XCTAssertEqual(SpeechText.join("Guten ", "Tag"), "Guten Tag")
        XCTAssertEqual(SpeechText.join("Guten Tag", "."), "Guten Tag.")
        XCTAssertEqual(SpeechText.join("", "Tag"), "Tag")
        XCTAssertEqual(SpeechText.join("你好", "世界"), "你好世界")
    }

    func testFreshStartIsRecognised() {
        XCTAssertTrue(SpeechText.startedOver(previous: "Guten Tag, wie geht es Ihnen", current: "Mir"))
        XCTAssertFalse(SpeechText.startedOver(previous: "Guten Tag, wie geht", current: "Guten Tag, wie geht es"))
        XCTAssertFalse(SpeechText.startedOver(previous: "", current: "Hallo"))
    }
}

final class PhoneticsTests: XCTestCase {

    func testRussianForGermanReaders() {
        let examples = [
            "Добрый день!": "Dobryj djen!",
            "Спасибо": "Spassibo",
            "Как вас зовут?": "Kak was sowut?",
            "Здравствуйте": "Sdrastwujtje",
            "много": "mnogo",
            "доброго утра": "dobrowo utra"
        ]
        for (text, expected) in examples {
            XCTAssertEqual(Phonetics.reading(of: text, in: .russian, for: .german), expected)
        }
    }

    func testGermanForRussianReaders() {
        let examples = [
            "Guten Tag": "Гутен Таг",
            "Ich heiße Peter": "Их хайсе Петер",
            "Schneider": "Шнайдер",
            "Müller": "Мюллер",
            "Bauer": "Бауэр",
            "Julia": "Юлия"
        ]
        for (text, expected) in examples {
            XCTAssertEqual(Phonetics.reading(of: text, in: .german, for: .russian), expected)
        }
    }

    func testNoHelpWithinTheSameScript() {
        XCTAssertNil(Phonetics.reading(of: "Hello", in: .english, for: .german))
    }
}

final class FormalityTests: XCTestCase {

    private func formal(_ text: String, _ language: Language) -> String {
        FormalityAdjuster.adjust(text, language: language, to: .formal, source: text, sourceLanguage: language)
    }

    private func informal(_ text: String, _ language: Language) -> String {
        FormalityAdjuster.adjust(text, language: language, to: .informal, source: text, sourceLanguage: language)
    }

    func testGermanBecomesFormal() {
        XCTAssertEqual(formal("Kannst du mir helfen?", .german), "Können Sie mir helfen?")
        XCTAssertEqual(formal("Wie geht es dir?", .german), "Wie geht es Ihnen?")
        XCTAssertEqual(formal("Setz dich!", .german), "Setzen Sie sich!")
        XCTAssertEqual(formal("Er kommt fast immer zu spät.", .german), "Er kommt fast immer zu spät.")
    }

    func testGermanBecomesInformal() {
        XCTAssertEqual(informal("Können Sie mir helfen?", .german), "Kannst du mir helfen?")
        XCTAssertEqual(informal("Geben Sie mir Ihre Adresse.", .german), "Gib mir deine Adresse.")
        XCTAssertEqual(informal("Ich möchte Sie einladen.", .german), "Ich möchte dich einladen.")
    }

    func testRussianBecomesFormal() {
        XCTAssertEqual(formal("Как тебя зовут?", .russian), "Как вас зовут?")
        XCTAssertEqual(formal("Ты говоришь по-немецки?", .russian), "Вы говорите по-немецки?")
        XCTAssertEqual(formal("Ты готова?", .russian), "Вы готовы?")
    }

    func testRussianBecomesInformal() {
        XCTAssertEqual(informal("Вы можете мне помочь?", .russian), "Ты можешь мне помочь?")
        XCTAssertEqual(informal("Извините, где вокзал?", .russian), "Извини, где вокзал?")
    }

    func testAmbiguousSentencesStayUnchanged() {
        // The past tense would need to know whether the listener is a man or a woman.
        XCTAssertEqual(informal("Вы были вчера дома?", .russian), "Вы были вчера дома?")
        // "Sie" means "they" here, because the original does not address anybody.
        XCTAssertEqual(
            FormalityAdjuster.adjust("Sie sind sehr nett.", language: .german, to: .informal, source: "Они очень милые.", sourceLanguage: .russian),
            "Sie sind sehr nett."
        )
    }
}

final class GlossaryTests: XCTestCase {

    func testTermsAreReplacedAndProtected() {
        let rules = [GlossaryRule(term: "Kinderwagen", replacement: "коляска"), GlossaryRule(term: "Bosch", replacement: nil)]
        let (segments, used) = GlossaryMatcher.segments(of: "Der Kinderwagen ist von Bosch.", applying: rules, language: .german)
        XCTAssertEqual(segments.map(\.text).joined(), "Der коляска ist von Bosch.")
        XCTAssertEqual(segments.filter(\.isProtected).map(\.text), ["коляска", "Bosch"])
        XCTAssertEqual(used.count, 2)
    }

    func testLongerTermsWin() {
        let rules = [GlossaryRule(term: "Bahn", replacement: "дорога"), GlossaryRule(term: "Deutsche Bahn", replacement: nil)]
        let (segments, _) = GlossaryMatcher.segments(of: "Die Deutsche Bahn kommt.", applying: rules, language: .german)
        XCTAssertEqual(segments.filter(\.isProtected).map(\.text), ["Deutsche Bahn"])
    }

    func testPartsOfWordsAreNotTouched() {
        let rules = [GlossaryRule(term: "Rat", replacement: "совет")]
        let (segments, _) = GlossaryMatcher.segments(of: "Der Rathausplatz ist schön.", applying: rules, language: .german)
        XCTAssertTrue(segments.allSatisfy { !$0.isProtected })
    }

    func testReplacingTheUsualTranslation() {
        XCTAssertEqual(GlossaryMatcher.replace("машина", with: "тачка", in: "Моя машина стоит здесь."), "Моя тачка стоит здесь.")
        XCTAssertEqual(GlossaryMatcher.replace("машина", with: "тачка", in: "Я вижу машину."), "Я вижу тачка.")
        XCTAssertNil(GlossaryMatcher.replace("дом", with: "хата", in: "Я вижу машину."))
    }

    func testNamesAreRecognisedInTheOtherScript() {
        XCTAssertTrue(NameDetector.survived("Schneider", in: "Я говорил с господином Шнайдером.", from: .german, to: .russian))
        XCTAssertFalse(NameDetector.survived("Schneider", in: "Я говорил с портным.", from: .german, to: .russian))
    }

    func testSimilarity() {
        XCTAssertEqual(NameDetector.similarity("abc", "abc"), 1)
        XCTAssertEqual(NameDetector.similarity("abc", "xyz"), 0)
        XCTAssertEqual(NameDetector.similarity("", ""), 1)
    }
}

final class PhrasebookTests: XCTestCase {

    func testPhrasebookIsCompleteAndAnswersKnownSentences() {
        XCTAssertFalse(Phrasebook.shared.categories.isEmpty)
        for phrase in Phrasebook.shared.categories.flatMap(\.phrases) {
            XCTAssertEqual(Set(phrase.text.keys), ["de", "ru", "en"], phrase.id)
        }
        XCTAssertEqual(Phrasebook.shared.translate("guten tag", from: .german, to: .russian), "Добрый день!")
        XCTAssertNil(Phrasebook.shared.translate("Der Mond ist aus Käse.", from: .german, to: .russian))
    }

    func testPhrasebookNeverGuesses() {
        // One letter turns this sentence into its opposite.
        XCTAssertNotNil(Phrasebook.shared.translate("Ich habe eine Allergie gegen Nüsse.", from: .german, to: .russian))
        XCTAssertNil(Phrasebook.shared.translate("Ich habe keine Allergie gegen Nüsse.", from: .german, to: .russian))
    }
}
