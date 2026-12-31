import AVFAudio
import Foundation

/// What a recogniser understood so far.
struct RecognizedSpeech: Equatable, Sendable {
    var text: String
    /// 0 to 1, or nil while iOS does not know it yet.
    var confidence: Double?

    static let empty = RecognizedSpeech(text: "", confidence: nil)
}

enum SpeechEngineEvent {
    /// The current sentence so far. Replaces earlier partial results.
    case partial(RecognizedSpeech)
    /// The finished sentence. The next partial result starts a new one.
    case final(RecognizedSpeech)
    /// The recogniser cannot continue.
    case failed(Error)
}

struct SpeechEngineOptions {
    /// Names and special terms the recogniser should expect.
    var vocabulary: [String] = []
    /// Prefers quick results over accurate ones.
    var isFast = true
    /// The speakers are some distance away, for example around a table.
    var isFarField = false
    /// Finishes sentences by itself during long speech. Used when only one recogniser runs.
    var commitsSentences = false
    /// iOS 18 only: allows Apple's servers for languages without on-device recognition.
    var allowsServer = false
    var isOnline = true
    /// Both languages of the session. Their models must stay installed.
    var languagesInUse: [Language] = []
}

/// A speech recogniser for one language.
@MainActor
protocol SpeechEngine: AnyObject {
    nonisolated var language: Language { get }
    var onEvent: ((SpeechEngineEvent) -> Void)? { get set }

    func start() async throws
    /// Ends the current sentence. Always answers with exactly one `.final` event, which may be empty.
    func finishUtterance()
    func stop()

    /// Called on the audio queue.
    nonisolated func append(_ buffer: AVAudioPCMBuffer)
}

enum SpeechEngineError: LocalizedError {
    case unsupportedLanguage(Language)
    case needsDownload(Language)
    case needsDictationLanguage(Language)
    case unavailable(Language)

    var errorDescription: String? {
        switch self {
        case .unsupportedLanguage(let language):
            String(localized: "iOS cannot recognise spoken \(language.name) on this device. You can still type text.")
        case .needsDownload(let language):
            String(localized: "The speech pack for \(language.name) is not installed yet. Connect to the internet once to download it.")
        case .needsDictationLanguage(let language):
            String(localized: "Offline recognition for \(language.name) is missing. Add the language in iOS Settings under General, Keyboard, Dictation.")
        case .unavailable(let language):
            String(localized: "Speech recognition for \(language.name) is not available at the moment. Please try again shortly.")
        }
    }
}

/// Picks the best recogniser that this device offers for a language:
/// 1. Apple's new conversation model (iOS 26 or later, newer iPhones, includes German)
/// 2. Apple's new dictation model (iOS 26 or later, more languages, includes Russian)
/// 3. The classic recogniser (iOS 18 and as a fallback)
@MainActor
enum SpeechEngineFactory {
    static func startEngine(for language: Language, options: SpeechEngineOptions) async throws -> any SpeechEngine {
        if #available(iOS 26.0, *), let model = await AnalyzerSpeechEngine.model(for: language) {
            let engine = AnalyzerSpeechEngine(language: language, model: model, options: options)
            do {
                try await engine.start()
                return engine
            } catch {
                engine.stop()
                // Try the classic recogniser before giving up.
                if let classic = try? ClassicSpeechEngine(language: language, options: options) {
                    try await classic.start()
                    return classic
                }
                throw error
            }
        }
        let classic = try ClassicSpeechEngine(language: language, options: options)
        try await classic.start()
        return classic
    }
}

/// Passes audio from the audio queue to the recogniser and keeps it safe
/// while no recogniser is ready, so that no word gets lost.
final class AudioSink: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((AVAudioPCMBuffer) -> Void)?
    private var held: [AVAudioPCMBuffer] = []
    private var isClosed = false

    func connect(_ handler: @escaping (AVAudioPCMBuffer) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.handler = handler
        held.forEach(handler)
        held.removeAll()
    }

    /// Collects audio until the next `connect`.
    func hold() {
        lock.lock()
        defer { lock.unlock() }
        handler = nil
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        handler = nil
        held.removeAll()
        isClosed = true
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        if let handler {
            handler(buffer)
        } else {
            held.append(buffer)
            if held.count > 150 { held.removeFirst() }      // about six seconds
        }
    }
}
