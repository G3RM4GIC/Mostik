import AVFAudio
import Foundation
import Speech

/// Speech recognition with `SFSpeechRecognizer`, for iOS 18 and as a fallback on newer versions.
/// Runs on the device whenever iOS has the language installed.
@MainActor
final class ClassicSpeechEngine: SpeechEngine {
    nonisolated let language: Language
    var onEvent: ((SpeechEngineEvent) -> Void)?

    private let recognizer: SFSpeechRecognizer
    private let options: SpeechEngineOptions
    private let sink = AudioSink()
    private var current: Run?
    private var quickFailures = 0
    private var isStopped = false

    /// One recognition request, which covers one sentence or a few.
    private final class Run {
        let request = SFSpeechAudioBufferRecognitionRequest()
        var task: SFSpeechRecognitionTask?
        /// Words that iOS dropped from its running result after a pause.
        var prefix = ""
        var text = ""
        var confidence: Double?
        var isEnding = false
        var isClosed = false
        let startedAt = Date()

        var fullText: String { SpeechText.join(prefix, text) }
    }

    init(language: Language, options: SpeechEngineOptions) throws {
        guard let recognizer = SFSpeechRecognizer(locale: language.locale) else {
            throw SpeechEngineError.unsupportedLanguage(language)
        }
        guard recognizer.supportsOnDeviceRecognition || (options.allowsServer && options.isOnline) else {
            throw SpeechEngineError.needsDictationLanguage(language)
        }
        self.language = language
        self.recognizer = recognizer
        self.options = options
    }

    func start() async throws {
        guard recognizer.isAvailable else { throw SpeechEngineError.unavailable(language) }
        beginRun()
    }

    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        sink.push(buffer)
    }

    func finishUtterance() {
        guard let run = current, !run.isEnding else {
            onEvent?(.final(.empty))
            return
        }
        run.isEnding = true
        sink.hold()                         // New audio waits for the next request.
        run.request.endAudio()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1100))
            self?.close(run)                // Use the last partial text if no answer came.
        }
    }

    func stop() {
        isStopped = true
        sink.close()
        current?.isClosed = true
        current?.request.endAudio()
        current?.task?.cancel()
        current = nil
    }

    private func beginRun() {
        guard !isStopped else { return }
        let run = Run()
        let request = run.request
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.contextualStrings = Array(options.vocabulary.prefix(100))
        current = run
        run.task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // The recogniser answers on its `queue`, which is the main queue unless changed.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.receive(result, error, for: run)
                }
            }
        }
        sink.connect { buffer in request.append(buffer) }
    }

    private func receive(_ result: SFSpeechRecognitionResult?, _ error: Error?, for run: Run) {
        guard !run.isClosed, !isStopped else { return }

        if let result {
            let text = result.bestTranscription.formattedString
            // Since iOS 18 the running result can start over after a pause. Keep the earlier words.
            if SpeechText.startedOver(previous: run.text, current: text) {
                run.prefix = run.fullText
            }
            // The final result sometimes contains everything again.
            if result.isFinal, !run.prefix.isEmpty, text.hasPrefix(run.prefix.prefix(12)) {
                run.prefix = ""
            }
            run.text = text
            quickFailures = 0
            if result.isFinal {
                run.confidence = Self.confidence(of: result.bestTranscription)
                close(run)
            } else {
                onEvent?(.partial(RecognizedSpeech(text: run.fullText, confidence: nil)))
            }
            return
        }

        guard let error else { return }
        let failedAtOnce = run.fullText.isEmpty && !run.isEnding && Date().timeIntervalSince(run.startedAt) < 1
        if failedAtOnce {
            quickFailures += 1
            if quickFailures > 3 {
                run.isClosed = true
                onEvent?(.failed(error))
                return
            }
        }
        // "No speech detected" and time limits land here. Deliver what we have and go on.
        close(run)
    }

    private func close(_ run: Run) {
        guard !run.isClosed, !isStopped else { return }
        run.isClosed = true
        run.task?.cancel()
        if run.isEnding || !run.fullText.isEmpty {
            onEvent?(.final(RecognizedSpeech(text: run.fullText, confidence: run.confidence)))
        }
        if current === run { beginRun() }
    }

    private static func confidence(of transcription: SFTranscription) -> Double? {
        let values = transcription.segments.map { Double($0.confidence) }.filter { $0 > 0 }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

/// Small helpers for putting recognised pieces together.
enum SpeechText {
    /// Joins two pieces with a space where the language needs one.
    static func join(_ first: String, _ second: String) -> String {
        guard let last = first.last else { return second }
        guard let next = second.first else { return first }
        if last.isWhitespace || next.isWhitespace || ",.;:!?…".contains(next) { return first + second }
        if isWrittenWithoutSpaces(last) && isWrittenWithoutSpaces(next) { return first + second }
        return first + " " + second
    }

    /// True when the text is not a revision of the previous one but a fresh start.
    static func startedOver(previous: String, current: String) -> Bool {
        guard previous.count >= 8, !current.isEmpty, current.count * 5 < previous.count * 3 else { return false }
        let shared = zip(previous.lowercased(), current.lowercased()).prefix { $0 == $1 }.count
        return shared < min(4, current.count)
    }

    static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmed.last else { return false }
        return ".!?…。！？".contains(last)
    }

    private static func isWrittenWithoutSpaces(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x9FFF, 0x0E00...0x0E7F: return true
        default: return false
        }
    }
}
