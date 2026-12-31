import XCTest
@testable import Mostik

final class VoiceActivityDetectorTests: XCTestCase {
    private let step = 0.04

    /// Feeds the same loudness for a while and returns all events.
    private func feed(_ detector: inout VoiceActivityDetector, level: Float, seconds: Double) -> [VoiceActivityDetector.Event] {
        (0..<Int(seconds / step)).compactMap { _ in detector.process(level: level, duration: step) }
    }

    func testSpeechAndPauseAreFound() {
        var detector = VoiceActivityDetector(sensitivity: 0.5, pauseLength: 0.8)
        XCTAssertEqual(feed(&detector, level: -62, seconds: 1), [])
        XCTAssertEqual(feed(&detector, level: -28, seconds: 1), [.started])
        XCTAssertEqual(feed(&detector, level: -60, seconds: 0.5), [])
        XCTAssertEqual(feed(&detector, level: -60, seconds: 0.6), [.paused])
    }

    func testShortNoiseIsIgnored() {
        var detector = VoiceActivityDetector(sensitivity: 0.5, pauseLength: 0.8)
        _ = feed(&detector, level: -62, seconds: 1)
        XCTAssertEqual(feed(&detector, level: -25, seconds: 0.08), [])
        XCTAssertEqual(feed(&detector, level: -62, seconds: 1), [])
    }

    func testHighSensitivityHearsQuietVoices() {
        var deaf = VoiceActivityDetector(sensitivity: 0, pauseLength: 0.8)
        var sharp = VoiceActivityDetector(sensitivity: 1, pauseLength: 0.8)
        _ = feed(&deaf, level: -65, seconds: 1)
        _ = feed(&sharp, level: -65, seconds: 1)
        XCTAssertEqual(feed(&deaf, level: -45, seconds: 0.5), [])
        XCTAssertEqual(feed(&sharp, level: -45, seconds: 0.5), [.started])
    }

    func testConstantNoiseStopsCountingAsSpeech() {
        var detector = VoiceActivityDetector(sensitivity: 0.5, pauseLength: 0.8)
        XCTAssertEqual(feed(&detector, level: -35, seconds: 60), [.started, .paused])
    }
}

final class SpeakerTrackerTests: XCTestCase {

    private func voice(pitch hertz: Double, tilt: Double) -> VoiceProfile {
        VoiceProfile(pitch: log2(hertz), bands: (0..<18).map { (Double($0) - 8.5) * tilt })
    }

    func testDifferentVoicesGetDifferentNumbers() {
        var tracker = SpeakerTracker(maximumSpeakers: 4)
        XCTAssertEqual(tracker.identify(voice(pitch: 110, tilt: -1.5)), 0)
        XCTAssertEqual(tracker.identify(voice(pitch: 215, tilt: -0.8)), 1)
        XCTAssertEqual(tracker.identify(voice(pitch: 114, tilt: -1.45)), 0)
        XCTAssertEqual(tracker.identify(voice(pitch: 208, tilt: -0.85)), 1)
    }

    func testMaximumIsRespected() {
        var tracker = SpeakerTracker(maximumSpeakers: 2)
        _ = tracker.identify(voice(pitch: 100, tilt: -1.5))
        _ = tracker.identify(voice(pitch: 220, tilt: -0.5))
        _ = tracker.identify(voice(pitch: 320, tilt: 0.5))
        XCTAssertEqual(tracker.speakerCount, 2)
    }

    func testPitchOfASimpleTone() throws {
        let rate = 48_000.0
        let frame = (0..<2048).map { Float(sin(2 * Double.pi * 200 * Double($0) / rate)) }
        let pitch = try XCTUnwrap(VoiceProfileExtractor.pitch(of: frame, sampleRate: rate))
        XCTAssertEqual(pow(2, pitch), 200, accuracy: 8)
    }
}

final class LanguageArbiterTests: XCTestCase {

    func testTheMoreCertainRecogniserWins() throws {
        let decision = try XCTUnwrap(LanguageArbiter.decide([
            .init(language: .german, text: "Guten Tag, wie geht es Ihnen heute?", confidence: 0.92),
            .init(language: .russian, text: "гутен так ви", confidence: 0.31)
        ], current: nil))
        XCTAssertEqual(decision.winner.language, .german)
        XCTAssertEqual(decision.runnerUp?.language, .russian)
    }

    func testEmptyResultsDoNotCount() {
        XCTAssertNil(LanguageArbiter.decide([.init(language: .german, text: "  ", confidence: nil)], current: nil))
        let decision = LanguageArbiter.decide([
            .init(language: .german, text: "", confidence: nil),
            .init(language: .russian, text: "Да", confidence: nil)
        ], current: .german)
        XCTAssertEqual(decision?.winner.language, .russian)
        XCTAssertNil(decision?.runnerUp)
    }
}

final class PreferencesTests: XCTestCase {

    func testMissingValuesGetDefaults() throws {
        let old = try XCTUnwrap(#"{"secondLanguage":"uk","textSize":40}"#.data(using: .utf8))
        let preferences = Preferences.decode(from: old)
        XCTAssertEqual(preferences.secondLanguage, "uk")
        XCTAssertEqual(preferences.textSize, 40)
        XCTAssertEqual(preferences.firstLanguage, "de")
        XCTAssertTrue(preferences.noiseFilter)
    }

    func testDamagedDataIsIgnored() {
        XCTAssertEqual(Preferences.decode(from: Data("nonsense".utf8)), Preferences())
        XCTAssertEqual(Preferences.decode(from: nil), Preferences())
    }

    func testPrivateByDefault() {
        let preferences = Preferences()
        XCTAssertFalse(preferences.cloudEnabled)
        XCTAssertFalse(preferences.allowsAppleServerSpeech)
        XCTAssertFalse(preferences.includesHistoryInBackup)
        XCTAssertFalse(preferences.widgetShowsLastTranslation)
        XCTAssertFalse(preferences.continuesInBackground)
    }
}

final class PictureTextTests: XCTestCase {

    private func line(_ text: String, y: Double, x: Double = 0.1, width: Double = 0.6) -> RecognizedBlock {
        RecognizedBlock(text: text, box: CGRect(x: x, y: y, width: width, height: 0.03))
    }

    func testLinesOfAParagraphAreJoined() {
        let blocks = TextRecognizer.paragraphs(from: [
            line("Bitte die Tür", y: 0.10), line("leise schließen.", y: 0.135), line("Danke!", y: 0.40)
        ])
        XCTAssertEqual(blocks.map(\.text), ["Bitte die Tür leise schließen.", "Danke!"])
    }

    func testHyphensAtTheEndOfALineDisappear() {
        let blocks = TextRecognizer.paragraphs(from: [line("Eine gute Über-", y: 0.10), line("setzung", y: 0.135)])
        XCTAssertEqual(blocks.map(\.text), ["Eine gute Übersetzung"])
    }

    func testColumnsStayApart() {
        let blocks = TextRecognizer.paragraphs(from: [
            line("Suppe", y: 0.10, x: 0.05, width: 0.2), line("4,50", y: 0.10, x: 0.75, width: 0.1)
        ])
        XCTAssertEqual(blocks.count, 2)
    }
}

final class PendingActionTests: XCTestCase {

    func testLinksOfWidgets() throws {
        let url = try XCTUnwrap(URL(string: "mostik://listen"))
        XCTAssertEqual(PendingAction(url: url), .listen)
        XCTAssertEqual(PendingAction.camera.url.absoluteString, "mostik://camera")
        XCTAssertNil(PendingAction(url: try XCTUnwrap(URL(string: "https://example.com/listen"))))
        XCTAssertNil(PendingAction(url: try XCTUnwrap(URL(string: "mostik://unknown"))))
    }
}
