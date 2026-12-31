import AVFAudio
import CoreMedia
import Foundation
import Speech

/// Speech recognition with Apple's newer `SpeechAnalyzer`, available from iOS 26.
/// Everything runs on the device; iOS downloads each language model once.
@available(iOS 26.0, *)
@MainActor
final class AnalyzerSpeechEngine: SpeechEngine {
    enum Model {
        /// Best quality for conversations, but only for some languages and newer iPhones.
        case conversation(Locale)
        /// The model of the system dictation, for more languages and all iPhones.
        case dictation(Locale)
    }

    nonisolated let language: Language
    var onEvent: ((SpeechEngineEvent) -> Void)?

    private let model: Model
    private let options: SpeechEngineOptions
    private let sink = AudioSink()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?

    /// Words of the current sentence that will not change any more.
    private var settled = ""
    /// Words that may still change, and where they begin in the audio.
    private var volatile = ""
    private var volatileStart = 0.0
    private var confidenceSum = 0.0
    private var confidenceWeight = 0.0
    private var isFinishing = false
    private var isStopped = false

    init(language: Language, model: Model, options: SpeechEngineOptions) {
        self.language = language
        self.model = model
        self.options = options
    }

    /// The best model for a language on this device, or nil if there is none.
    static func model(for language: Language) async -> Model? {
        if SpeechTranscriber.isAvailable,
           let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) {
            return .conversation(locale)
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.locale) {
            return .dictation(locale)
        }
        return nil
    }

    // MARK: Session

    func start() async throws {
        let module: any SpeechModule
        switch model {
        case .conversation(let locale):
            let transcriber = Self.conversationModule(locale, options)
            module = transcriber
            try await install(module)
            results = Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        self?.receive(result.text, isFinal: result.isFinal, start: result.range.start.seconds)
                    }
                } catch {
                    self?.fail(error)
                }
            }
        case .dictation(let locale):
            let transcriber = Self.dictationModule(locale, options)
            module = transcriber
            try await install(module)
            results = Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        self?.receive(result.text, isFinal: result.isFinal, start: result.range.start.seconds)
                    }
                } catch {
                    self?.fail(error)
                }
            }
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
              let converter = BufferConverter(target: format)
        else { throw SpeechEngineError.needsDownload(language) }

        let analyzer = SpeechAnalyzer(modules: [module], options: Self.analyzerOptions)
        if !options.vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings = [.general: Array(options.vocabulary.prefix(100))]
            try? await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: stream)
        guard !isStopped else {
            await analyzer.cancelAndFinishNow()
            return
        }
        self.analyzer = analyzer
        input = continuation
        sink.connect { buffer in
            guard let converted = converter.convert(buffer) else { return }
            continuation.yield(AnalyzerInput(buffer: converted))
        }
    }

    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        sink.push(buffer)
    }

    func finishUtterance() {
        guard let analyzer, !isFinishing else {
            onEvent?(.final(.empty))
            return
        }
        isFinishing = true
        Task { [weak self] in
            try? await analyzer.finalize(through: nil)
            let boundary = await analyzer.volatileRange?.start.seconds ?? .infinity
            await self?.deliverFinal(boundary: boundary)
        }
    }

    func stop() {
        isStopped = true
        sink.close()
        input?.finish()
        results?.cancel()
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
    }

    // MARK: Results

    private func receive(_ text: AttributedString, isFinal: Bool, start: Double) {
        guard !isStopped else { return }
        let plain = String(text.characters)
        if isFinal {
            settled = SpeechText.join(settled, plain)
            volatile = ""
            collectConfidence(from: text)
        } else {
            volatile = plain
            volatileStart = start
        }
        guard !isFinishing else { return }

        if isFinal, options.commitsSentences, SpeechText.endsSentence(settled) {
            let speech = RecognizedSpeech(text: settled, confidence: averageConfidence)
            beginSentence()
            onEvent?(.final(speech))
        } else {
            onEvent?(.partial(RecognizedSpeech(text: SpeechText.join(settled, volatile), confidence: averageConfidence)))
        }
    }

    /// `finalize` returns as soon as the results are published; reading them takes a moment longer.
    private func deliverFinal(boundary: Double) async {
        var attempts = 0
        while !volatile.isEmpty, volatileStart < boundary, attempts < 20 {
            attempts += 1
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard !isStopped else { return }
        // Words that begin after the boundary already belong to the next sentence.
        let next = volatileStart >= boundary ? volatile : ""
        let text = next.isEmpty ? SpeechText.join(settled, volatile) : settled
        let speech = RecognizedSpeech(text: text, confidence: averageConfidence)
        beginSentence()
        volatile = next
        isFinishing = false
        onEvent?(.final(speech))
        if !next.isEmpty { onEvent?(.partial(RecognizedSpeech(text: next, confidence: nil))) }
    }

    private func beginSentence() {
        settled = ""
        volatile = ""
        confidenceSum = 0
        confidenceWeight = 0
    }

    private func fail(_ error: Error) {
        guard !isStopped, !(error is CancellationError) else { return }
        onEvent?(.failed(error))
    }

    private func collectConfidence(from text: AttributedString) {
        for run in text.runs {
            guard let value = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else { continue }
            let length = Double(text[run.range].characters.count)
            confidenceSum += Double(value) * length
            confidenceWeight += length
        }
    }

    private var averageConfidence: Double? {
        confidenceWeight > 0 ? confidenceSum / confidenceWeight : nil
    }

    // MARK: Configuration

    /// The same configuration as in a session, for checking and downloading the model.
    static func module(for model: Model) -> any SpeechModule {
        switch model {
        case .conversation(let locale): return conversationModule(locale, SpeechEngineOptions())
        case .dictation(let locale): return dictationModule(locale, SpeechEngineOptions())
        }
    }

    static func conversationModule(_ locale: Locale, _ options: SpeechEngineOptions) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: options.isFast ? [.volatileResults, .fastResults] : [.volatileResults],
            attributeOptions: [.transcriptionConfidence]
        )
    }

    static func dictationModule(_ locale: Locale, _ options: SpeechEngineOptions) -> DictationTranscriber {
        DictationTranscriber(
            locale: locale,
            contentHints: options.isFarField ? [.farField] : [],
            transcriptionOptions: [.punctuation],
            reportingOptions: options.isFast ? [.volatileResults, .frequentFinalization] : [.volatileResults],
            attributeOptions: [.transcriptionConfidence]
        )
    }

    private static var analyzerOptions: SpeechAnalyzer.Options {
        #if compiler(>=6.4)
        // From iOS 27 an app may run several recognisers on purpose.
        // Automatic language detection needs two of them at once.
        if #available(iOS 27.0, *) {
            return SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering, ignoresResourceLimits: true)
        }
        #endif
        return SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering)
    }

    /// iOS lets every app reserve speech models for a few languages only. If all places are taken,
    /// this gives up languages that are not in use. Switching back downloads the model again if needed.
    static func makeRoom(for language: Language, keeping inUse: [Language]) async {
        func code(_ locale: Locale) -> String { locale.language.languageCode?.identifier ?? locale.identifier }
        let needed = Set(([language] + inUse).map(\.code))
        let reserved = await AssetInventory.reservedLocales
        guard !reserved.contains(where: { code($0) == language.code }) else { return }
        var free = AssetInventory.maximumReservedLocales - reserved.count
        for locale in reserved where free < 1 && !needed.contains(code(locale)) {
            if await AssetInventory.release(reservedLocale: locale) { free += 1 }
        }
    }

    private func install(_ module: any SpeechModule) async throws {
        guard await AssetInventory.status(forModules: [module]) != .installed else { return }
        guard options.isOnline else { throw SpeechEngineError.needsDownload(language) }
        await Self.makeRoom(for: language, keeping: options.languagesInUse)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
    }
}

/// Converts microphone audio to the format the analyzer wants. Used only on the audio queue.
private final class BufferConverter: @unchecked Sendable {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?

    /// Lets the input block below hand out its buffer exactly once.
    private final class Delivery: @unchecked Sendable {
        var isDone = false
    }

    init?(target: AVAudioFormat) {
        guard target.sampleRate > 0 else { return nil }
        self.target = target
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == target { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }

        let delivery = Delivery()
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if delivery.isDone {
                inputStatus.pointee = .noDataNow
                return nil
            }
            delivery.isDone = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}
