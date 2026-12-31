import AVFoundation
import Foundation
import Observation

/// Speaks text with the voices installed on the device. Works offline.
@MainActor
@Observable
final class SpeechOutput: NSObject {
    /// The sentence being spoken, so that the views can highlight it.
    private(set) var speakingID: UUID?
    /// The word being spoken right now, as a range of the spoken text.
    private(set) var spokenRange: NSRange?
    private(set) var isSpeaking = false

    /// Tells the live session to ignore the microphone while the app speaks.
    @ObservationIgnored var onSpeakingChange: ((Bool) -> Void)?
    /// The microphone manages the audio session while it is on.
    @ObservationIgnored var isMicrophoneActive: () -> Bool = { false }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var pending: [ObjectIdentifier: UUID?] = [:]

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        synthesizer.delegate = self
    }

    /// - Parameter interrupting: Pass false to queue the text behind what is being spoken.
    func speak(_ text: String, in language: Language, id: UUID? = nil, interrupting: Bool = true) {
        let content = text.trimmed
        guard !content.isEmpty else { return }
        if interrupting { stop() }
        if !isMicrophoneActive() { activatePlayback() }

        let utterance = AVSpeechUtterance(string: content)
        utterance.voice = voice(for: language)
        utterance.rate = Float(settings.prefs.speechRate)
        utterance.postUtteranceDelay = 0.1
        pending[ObjectIdentifier(utterance)] = .some(id)
        if speakingID == nil { speakingID = id }
        setSpeaking(true)
        synthesizer.speak(utterance)
    }

    func stop() {
        guard isSpeaking else { return }
        pending.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
        finish()
    }

    func toggle(_ text: String, in language: Language, id: UUID) {
        if speakingID == id, isSpeaking { stop() } else { speak(text, in: language, id: id) }
    }

    // MARK: Voices

    /// The person's choice, or the best installed voice of the preferred gender.
    func voice(for language: Language) -> AVSpeechSynthesisVoice? {
        if let id = settings.prefs.voiceIDs[language.id], let chosen = AVSpeechSynthesisVoice(identifier: id) {
            return chosen
        }
        let voices = Self.voices(for: language)
        let matching = switch settings.prefs.voiceGender {
        case .any: voices
        case .female: voices.filter { $0.gender == .female }
        case .male: voices.filter { $0.gender == .male }
        }
        return matching.first ?? voices.first ?? AVSpeechSynthesisVoice(language: language.speechLocale)
    }

    /// Installed voices for a language, best quality first.
    static func voices(for language: Language) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { voice in
                guard !voice.voiceTraits.contains(.isNoveltyVoice) else { return false }
                if language.code == "zh" { return voice.language == language.speechLocale }
                return voice.language.split(separator: "-").first.map(String.init) == language.code
            }
            .sorted { first, second in
                if first.quality != second.quality { return first.quality.rawValue > second.quality.rawValue }
                let firstIsHome = first.language == language.speechLocale
                let secondIsHome = second.language == language.speechLocale
                if firstIsHome != secondIsHome { return firstIsHome }
                return first.name < second.name
            }
    }

    // MARK: Audio session

    private func activatePlayback() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
    }

    private func finish() {
        speakingID = nil
        spokenRange = nil
        setSpeaking(false)
        if !isMicrophoneActive() {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func setSpeaking(_ value: Bool) {
        guard isSpeaking != value else { return }
        isSpeaking = value
        onSpeakingChange?(value)
    }

    // MARK: Progress

    private func didStart(_ key: ObjectIdentifier) {
        guard let id = pending[key] else { return }
        speakingID = id
        spokenRange = nil
    }

    private func willSpeak(_ range: NSRange, key: ObjectIdentifier) {
        guard pending[key] != nil else { return }
        spokenRange = range
    }

    private func didEnd(_ key: ObjectIdentifier) {
        guard pending.removeValue(forKey: key) != nil else { return }
        if pending.isEmpty { finish() }
    }
}

extension SpeechOutput: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in self.didStart(key) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance
    ) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in self.willSpeak(characterRange, key: key) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in self.didEnd(key) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in self.didEnd(key) }
    }
}
