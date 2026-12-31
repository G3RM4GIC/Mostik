import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit

/// A short message for the person, shown as a banner.
struct Notice: Identifiable, Equatable {
    enum Action: Equatable {
        case none, openSettings, openLanguagePacks
    }

    let id = UUID()
    var symbol: String
    var message: String
    var action = Action.none

    static var microphoneDenied: Notice {
        Notice(
            symbol: "mic.slash",
            message: String(localized: "The microphone is switched off for this app. Allow it in the iOS settings."),
            action: .openSettings
        )
    }

    static var speechDenied: Notice {
        Notice(
            symbol: "mic.slash",
            message: String(localized: "Speech recognition is switched off for this app. Allow it in the iOS settings."),
            action: .openSettings
        )
    }

    init(symbol: String, message: String, action: Action = .none) {
        self.symbol = symbol
        self.message = message
        self.action = action
    }

    init(_ error: Error) {
        var isDownload = false
        if let failure = error as? TranslationFailure { isDownload = failure.suggestsDownload }
        if let failure = error as? SpeechEngineError, case .needsDownload = failure { isDownload = true }
        self.init(
            symbol: isDownload ? "arrow.down.circle" : "exclamationmark.triangle",
            message: error.localizedDescription,
            action: isDownload ? .openLanguagePacks : .none
        )
    }
}

/// The heart of the app: listens, recognises, translates, speaks and records the session.
///
/// Flow of a sentence:
/// `SpeechPipeline` → one or two `SpeechEngine`s → `LanguageArbiter` → `TextCleaner`
/// → `TranslationService` → `Utterance` in the history → views, voice, widgets, browser, other device.
@MainActor
@Observable
final class LiveSession {
    enum Phase: Equatable {
        case idle
        case preparing
        case listening
        /// The microphone is off, but the last sentence is still being finished.
        case finishing
    }

    /// What is being said right now.
    struct Draft: Equatable {
        var original = ""
        var translation = ""
        var language: Language?
        var isEmpty: Bool { original.isEmpty }
    }

    enum Change {
        case listening(Bool)
        case draft
        case sentence(Utterance)
    }

    // MARK: State for the views

    private(set) var phase: Phase = .idle
    /// Loudness from 0 to 1.
    private(set) var level = 0.0
    private(set) var isHearingSpeech = false
    private(set) var draft = Draft()
    private(set) var utterances: [Utterance] = []
    private(set) var conversation: Conversation?
    /// The language the app listens for at the moment.
    private(set) var activeSide = LanguageChoice.automatic
    var notice: Notice?

    // MARK: Dependencies

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let languages: LanguageCatalog
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private let translation: TranslationService
    @ObservationIgnored private let voice: SpeechOutput
    @ObservationIgnored private let network: NetworkMonitor
    @ObservationIgnored var onChange: ((Change) -> Void)?

    // MARK: Internals

    private struct Candidate {
        /// Parts that the recogniser finished while the sentence went on.
        var committed = ""
        var partial = ""
        var confidence: Double?
        var isDone = false
        var text: String { SpeechText.join(committed, partial) }
    }

    @ObservationIgnored private let pipeline = SpeechPipeline()
    @ObservationIgnored private var engines: [any SpeechEngine] = []
    /// Results of the running sentence by language code.
    @ObservationIgnored private var candidates: [String: Candidate] = [:]
    /// The beginning of the next sentence that arrived while the last one was being finished.
    @ObservationIgnored private var early: [String: Candidate] = [:]
    /// Recognisers that answered too late. Their answer is already in the transcript.
    @ObservationIgnored private var lateAnswers: [String: Int] = [:]
    @ObservationIgnored private var isClosing = false
    @ObservationIgnored private var closeTimer: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var lastChange = Date()
    @ObservationIgnored private var lastLanguage: Language?
    @ObservationIgnored private var stopsWhenReady = false
    @ObservationIgnored private var nextSide: LanguageChoice?
    @ObservationIgnored private var resumesAfterInterruption = false

    @ObservationIgnored private var tracker = SpeakerTracker(maximumSpeakers: 4)
    @ObservationIgnored private var currentSpeaker: Int?
    /// Sentences since the last pause that still wait for a speaker.
    @ObservationIgnored private var unlabelled: [Utterance] = []

    @ObservationIgnored private var draftNeedsTranslation = false
    @ObservationIgnored private var draftTask: Task<Void, Never>?
    @ObservationIgnored private var translationQueue: Task<Void, Never>?

    init(
        settings: AppSettings, languages: LanguageCatalog, history: HistoryStore,
        translation: TranslationService, voice: SpeechOutput, network: NetworkMonitor
    ) {
        self.settings = settings
        self.languages = languages
        self.history = history
        self.translation = translation
        self.voice = voice
        self.network = network

        pipeline.onLevel = { [weak self] level, isSpeaking in
            self?.level = level
            self?.isHearingSpeech = isSpeaking
        }
        pipeline.onPause = { [weak self] profile in self?.speakerPaused(profile) }
        pipeline.onInterruption = { [weak self] interruption in self?.interrupted(interruption) }
        voice.isMicrophoneActive = { [weak self] in self?.pipeline.isCapturing ?? false }
        voice.onSpeakingChange = { [weak self] isSpeaking in self?.voiceChanged(isSpeaking) }
    }

    private var prefs: Preferences { settings.prefs }

    var first: Language { languages.language(prefs.firstLanguage) }
    var second: Language { languages.language(prefs.secondLanguage) }
    var isActive: Bool { phase != .idle }

    /// The language that a sentence is translated into.
    func counterpart(of language: Language) -> Language {
        language.id == second.id ? first : second
    }

    func speakerLabel(for utterance: Utterance) -> String? {
        if let author = utterance.author { return author }
        guard prefs.labelSpeakers, let index = utterance.speakerIndex, let conversation = utterance.conversation else { return nil }
        return conversation.speakerName(index)
    }

    // MARK: - Start and stop

    func toggle() {
        if phase == .idle { start() } else { stop() }
    }

    /// - Parameter side: The language to listen for, or nil for the setting.
    func start(side: LanguageChoice? = nil) {
        guard phase == .idle else { return }
        phase = .preparing
        notice = nil
        stopsWhenReady = false
        activeSide = side ?? prefs.spokenLanguage
        Task { await prepare() }
    }

    func stop() {
        nextSide = nil
        finish()
    }

    /// Listens for one side only. A second tap on the same side stops. Used by the face-to-face mode.
    func listen(to side: LanguageChoice) {
        switch phase {
        case .idle:
            start(side: side)
        case .listening where activeSide == side:
            stop()
        case .listening:
            nextSide = side
            finish()
        case .preparing, .finishing:
            nextSide = side
        }
    }

    /// Applies new settings, such as another language, to a running session.
    func restartIfListening() {
        translation.forgetCache()
        guard phase == .listening else { return }
        nextSide = prefs.spokenLanguage
        finish()
    }

    private func finish() {
        switch phase {
        case .idle, .finishing:
            break
        case .preparing:
            stopsWhenReady = true
            pipeline.stopCapture(releasingSession: false)
        case .listening:
            phase = .finishing
            pipeline.stopCapture(releasingSession: false)
            closeTurn(force: true)
        }
    }

    private func prepare() async {
        guard await Permissions.requestMicrophone() else { return cancel(.microphoneDenied) }
        guard await Permissions.requestSpeech() else { return cancel(.speechDenied) }
        // The button may have been released while iOS asked for permission.
        guard !stopsWhenReady else { return cancel(nil) }

        voice.stop()
        do {
            // The microphone starts first. The pipeline keeps the sound until a recogniser is ready.
            try pipeline.start(pipelineConfiguration)
            engines = try await startEngines()
        } catch {
            return cancel(Notice(error))
        }

        pipeline.attach(engines)
        tracker.maximumSpeakers = prefs.maximumSpeakers
        lastChange = Date()
        phase = .listening
        startWatchdog()
        UIApplication.shared.isIdleTimerDisabled = prefs.keepsScreenOn
        onChange?(.listening(true))
        if stopsWhenReady { finish() }
    }

    private func cancel(_ notice: Notice?) {
        tearDown()
        self.notice = notice
    }

    private func tearDown() {
        let wasListening = phase == .listening || phase == .finishing
        watchdog?.cancel()
        watchdog = nil
        closeTimer?.cancel()
        closeTimer = nil
        engines.forEach { $0.stop() }
        engines = []
        pipeline.detach()
        pipeline.stopCapture(releasingSession: !voice.isSpeaking)
        candidates = [:]
        early = [:]
        lateAnswers = [:]
        isClosing = false
        draft = Draft()
        level = 0
        isHearingSpeech = false
        unlabelled = []
        phase = .idle
        UIApplication.shared.isIdleTimerDisabled = false
        if wasListening { onChange?(.listening(false)) }

        if let side = nextSide {
            nextSide = nil
            start(side: side)
        }
    }

    private var pipelineConfiguration: SpeechPipeline.Configuration {
        SpeechPipeline.Configuration(
            capture: AudioCapture.Settings(
                sensitivity: prefs.microphoneSensitivity,
                noiseFilter: prefs.noiseFilter,
                preferredInputUID: prefs.preferredInputUID
            ),
            pauseLength: prefs.pauseLength,
            skipsSilence: savesEnergy,
            profilesVoices: prefs.labelSpeakers && prefs.mode.tracksVoices && !savesEnergy
        )
    }

    /// True in the app's battery saver and in the iOS Low Power Mode.
    var savesEnergy: Bool {
        prefs.batterySaver || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    // MARK: - Recognisers

    private func startEngines() async throws -> [any SpeechEngine] {
        if activeSide == .automatic, savesEnergy, first.id != second.id {
            // Detection needs two recognisers, which doubles the energy use.
            activeSide = .first
            notice = Notice(
                symbol: "battery.50percent",
                message: String(localized: "To save energy, the app listens for \(first.name) only. Tap a language at the top to switch.")
            )
        }
        if activeSide != .automatic || first.id == second.id {
            return [try await startEngine(for: activeSide == .second ? second : first, isAlone: true)]
        }
        let main = try await startEngine(for: first, isAlone: false)
        do {
            return [main, try await startEngine(for: second, isAlone: false)]
        } catch {
            main.stop()
            // This device cannot run two recognisers at once. Continue with one language.
            activeSide = .first
            notice = Notice(
                symbol: "person.2.wave.2",
                message: String(localized: "Automatic detection is not possible right now, so the app listens for \(first.name). Tap a language at the top to switch.")
            )
            return [try await startEngine(for: first, isAlone: true)]
        }
    }

    private func startEngine(for language: Language, isAlone: Bool) async throws -> any SpeechEngine {
        let options = SpeechEngineOptions(
            vocabulary: history.vocabulary(for: language),
            isFast: prefs.priority != .accurate,
            isFarField: prefs.mode == .meeting,
            commitsSentences: isAlone,
            allowsServer: prefs.allowsAppleServerSpeech,
            isOnline: network.isOnline,
            languagesInUse: [first, second]
        )
        let engine = try await SpeechEngineFactory.startEngine(for: language, options: options)
        engine.onEvent = { [weak self] event in self?.handle(event, from: language) }
        return engine
    }

    private func handle(_ event: SpeechEngineEvent, from language: Language) {
        guard phase == .listening || phase == .finishing else { return }
        switch event {
        case .partial(let speech):
            if isClosing, candidates[language.id]?.isDone == true {
                early[language.id, default: Candidate()].partial = speech.text
                return
            }
            var candidate = candidates[language.id] ?? Candidate()
            candidate.partial = speech.text
            candidate.confidence = speech.confidence ?? candidate.confidence
            candidates[language.id] = candidate
            lastChange = Date()
            refreshDraft()

        case .final(let speech):
            if let late = lateAnswers[language.id], late > 0 {
                lateAnswers[language.id] = late - 1
                return
            }
            var candidate = candidates[language.id] ?? Candidate()
            candidate.committed = SpeechText.join(candidate.committed, speech.text)
            candidate.partial = ""
            candidate.confidence = speech.confidence ?? candidate.confidence
            candidate.isDone = true
            candidates[language.id] = candidate
            lastChange = Date()
            if isClosing {
                if engines.allSatisfy({ candidates[$0.language.id]?.isDone == true }) { commitTurn() }
            } else if engines.count == 1 {
                commitTurn()                // A complete sentence during long speech.
            } else {
                refreshDraft()
            }

        case .failed(let error):
            engineFailed(error, language: language)
        }
    }

    private func engineFailed(_ error: Error, language: Language) {
        guard engines.count > 1 else {
            nextSide = nil
            cancel(Notice(error))
            return
        }
        // Continue with the language that still works.
        engines.removeAll { engine in
            guard engine.language.id == language.id else { return false }
            engine.stop()
            return true
        }
        candidates[language.id] = nil
        pipeline.attach(engines)
        activeSide = language.id == first.id ? .second : .first
        let remaining = engines.first?.language.name ?? ""
        notice = Notice(
            symbol: "person.2.wave.2",
            message: String(localized: "Automatic detection is not possible right now, so the app listens for \(remaining). Tap a language at the top to switch.")
        )
    }

    // MARK: - From speech to sentences

    private func speakerPaused(_ profile: VoiceProfile?) {
        guard phase == .listening else { return }
        if let profile {
            let speaker = tracker.identify(profile)
            currentSpeaker = speaker
            for utterance in unlabelled { utterance.speakerIndex = speaker }
        }
        unlabelled.removeAll()
        // While the button is held, pauses do not end the sentence.
        if prefs.inputMode == .continuous { closeTurn() }
    }

    /// Asks the recognisers for their final result of the current sentence.
    private func closeTurn(force: Bool = false) {
        guard !isClosing else { return }
        guard force || candidates.values.contains(where: { !$0.text.trimmed.isEmpty }) else { return }
        isClosing = true
        for id in candidates.keys { candidates[id]?.isDone = false }
        pipeline.afterPendingAudio { [weak self] in
            self?.engines.forEach { $0.finishUtterance() }
        }
        closeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.commitWithoutWaiting()
        }
    }

    /// A recogniser did not answer in time. Use what it had understood so far.
    private func commitWithoutWaiting() {
        for engine in engines where candidates[engine.language.id]?.isDone != true {
            lateAnswers[engine.language.id, default: 0] += 1
        }
        commitTurn()
    }

    private func commitTurn() {
        closeTimer?.cancel()
        closeTimer = nil
        let decision = LanguageArbiter.decide(arbiterCandidates, current: draft.language ?? lastLanguage)
        let provisional = draft.translation
        candidates = early
        early = [:]
        isClosing = false
        draft = Draft()
        if let decision { add(decision, provisional: provisional) }
        if phase == .finishing {
            tearDown()
        } else {
            refreshDraft()
        }
    }

    private var arbiterCandidates: [LanguageArbiter.Candidate] {
        [first, second].compactMap { language in
            guard let candidate = candidates[language.id] else { return nil }
            return LanguageArbiter.Candidate(language: language, text: candidate.text, confidence: candidate.confidence)
        }
    }

    private func add(_ decision: LanguageArbiter.Decision, provisional: String) {
        let language = decision.winner.language
        var text = TextCleaner.clean(decision.winner.text, language: language, removingFillers: prefs.filterFillers)
        text = TextCleaner.completePunctuation(of: text, language: language)
        let sentences = TextCleaner.sentences(in: text, language: language)
        lastLanguage = language
        for sentence in sentences {
            let isOnly = sentences.count == 1
            append(
                sentence, language: language, confidence: decision.winner.confidence,
                otherText: isOnly ? decision.runnerUp?.text : nil,
                provisional: isOnly ? provisional : ""
            )
        }
    }

    private func append(
        _ text: String, language: Language, confidence: Double?, otherText: String?, provisional: String
    ) {
        let utterance = Utterance(
            originalText: text, sourceLanguage: language.id, targetLanguage: counterpart(of: language).id
        )
        utterance.confidence = confidence
        utterance.otherText = otherText
        // Show the live translation until the better one arrives.
        utterance.translatedText = prefs.mode.translates ? provisional : ""
        if prefs.labelSpeakers {
            if prefs.mode.tracksVoices {
                utterance.speakerIndex = currentSpeaker
                unlabelled.append(utterance)
            } else {
                utterance.speakerIndex = language.id == first.id ? 0 : 1
            }
        }
        store(utterance)
        translate(utterance)
    }

    private func store(_ utterance: Utterance) {
        let conversation = self.conversation ?? history.makeConversation(
            mode: prefs.mode, first: first, second: second, isSaved: prefs.savesHistory
        )
        self.conversation = conversation
        history.add(utterance, to: conversation)
        withAnimation(.smooth(duration: 0.3)) { utterances.append(utterance) }
        if prefs.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        onChange?(.sentence(utterance))
    }

    // MARK: - Translation

    /// Translates sentences one after the other, so that they are also spoken in the right order.
    private func translate(_ utterance: Utterance, speaks: Bool = true) {
        guard prefs.mode.translates else { return }
        let previous = translationQueue
        translationQueue = Task { [weak self] in
            _ = await previous?.value
            await self?.performTranslation(of: utterance, speaks: speaks)
        }
    }

    private func performTranslation(of utterance: Utterance, speaks: Bool) async {
        guard utterance.modelContext != nil else { return }          // Deleted in the meantime.
        let source = languages.language(utterance.sourceLanguage)
        let target = languages.language(utterance.targetLanguage)
        do {
            let output = try await translation.translate(
                utterance.originalText, from: source, to: target, confidence: utterance.confidence
            )
            guard utterance.modelContext != nil else { return }
            withAnimation(.smooth(duration: 0.25)) { utterance.apply(output) }
            history.save(utterance)
            onChange?(.sentence(utterance))
            if speaks, prefs.autoSpeak { speak(utterance) }
        } catch is CancellationError {
            return
        } catch {
            guard utterance.modelContext != nil else { return }
            utterance.translationFailed = true
            history.save(utterance)
            if notice == nil { notice = Notice(error) }
        }
    }

    private func refreshDraft() {
        guard let best = LanguageArbiter.decide(arbiterCandidates, current: draft.language ?? lastLanguage)?.winner else {
            if !draft.isEmpty { draft = Draft() }
            return
        }
        var updated = draft
        if updated.language != best.language { updated.translation = "" }
        updated.language = best.language
        updated.original = TextCleaner.clean(best.text, language: best.language, removingFillers: prefs.filterFillers)
        guard updated != draft else { return }
        draft = updated
        onChange?(.draft)
        translateDraft()
    }

    /// Translates while somebody is still speaking, but never more often than the setting allows.
    private func translateDraft() {
        guard prefs.mode.translates, prefs.priority != .accurate, !draft.isEmpty else { return }
        draftNeedsTranslation = true
        guard draftTask == nil else { return }
        draftTask = Task { [weak self] in
            await self?.runDraftTranslation()
            self?.draftTask = nil
        }
    }

    private func runDraftTranslation() async {
        while draftNeedsTranslation, isActive {
            draftNeedsTranslation = false
            let snapshot = draft
            if let source = snapshot.language, !snapshot.isEmpty {
                let text = await translation.liveTranslation(of: snapshot.original, from: source, to: counterpart(of: source))
                // The sentence may have ended in the meantime.
                if let text, draft.language == source, !draft.isEmpty, draft.original.hasPrefix(snapshot.original.prefix(6)) {
                    draft.translation = text
                    onChange?(.draft)
                }
            }
            let pause: Duration = savesEnergy ? .milliseconds(1500) : prefs.priority == .fast ? .milliseconds(180) : .milliseconds(450)
            try? await Task.sleep(for: pause)
        }
    }

    // MARK: - Safety net

    /// Ends a sentence when the text has not changed for a while.
    /// This helps in noisy places, where the pause detection hears no silence.
    private func startWatchdog() {
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                self?.closeSettledTurn()
            }
        }
    }

    private func closeSettledTurn() {
        guard phase == .listening, prefs.inputMode == .continuous, !isClosing, !draft.isEmpty else { return }
        let quietTime = Date().timeIntervalSince(lastChange)
        let limit = prefs.pauseLength + (isHearingSpeech ? 2 : 0.6)
        if quietTime > limit || draft.original.count > 700 { closeTurn() }
    }

    // MARK: - Voice and interruptions

    func speak(_ utterance: Utterance) {
        if prefs.speaksOriginal {
            voice.speak(utterance.originalText, in: languages.language(utterance.sourceLanguage), id: nil, interrupting: false)
        }
        guard !utterance.translatedText.isEmpty else { return }
        voice.speak(utterance.translatedText, in: languages.language(utterance.targetLanguage), id: utterance.id, interrupting: false)
    }

    private func voiceChanged(_ isSpeaking: Bool) {
        guard isActive else { return }
        if isSpeaking {
            // Otherwise the app would translate its own voice.
            pipeline.setMuted(!AudioCapture.playsPrivately)
        } else {
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                if !voice.isSpeaking { pipeline.setMuted(false) }
            }
        }
    }

    private func interrupted(_ interruption: AudioCapture.Interruption) {
        switch interruption {
        case .began:
            guard isActive else { return }
            resumesAfterInterruption = phase == .listening
            stop()
            notice = Notice(symbol: "phone", message: String(localized: "Paused because of a call or another app."))
        case .ended(let shouldResume):
            guard shouldResume, resumesAfterInterruption else { return }
            resumesAfterInterruption = false
            notice = nil
            start()
        case .routeChanged:
            guard phase == .listening else { return }
            do { try pipeline.restartCapture() } catch { cancel(Notice(error)) }
        case .servicesReset:
            guard isActive else { return }
            cancel(Notice(symbol: "arrow.clockwise", message: String(localized: "iOS restarted the audio system. Please start listening again.")))
        }
    }

    // MARK: - Editing

    /// Adds typed text or a phrase to the session.
    /// - Parameter translation: A translation that is already known.
    func submit(_ text: String, language: Language, translation known: String? = nil) {
        let text = text.trimmed
        guard !text.isEmpty else { return }
        let utterance = Utterance(
            originalText: text, sourceLanguage: language.id, targetLanguage: counterpart(of: language).id
        )
        if prefs.labelSpeakers, !prefs.mode.tracksVoices { utterance.speakerIndex = language.id == first.id ? 0 : 1 }
        if let known, !known.isEmpty {
            utterance.apply(TranslationOutput(text: known, engine: .phrasebook, quality: .high))
            store(utterance)
            if prefs.autoSpeak { speak(utterance) }
        } else {
            store(utterance)
            translate(utterance)
        }
    }

    /// Adds a sentence from the other device of a shared session.
    func receive(_ message: PeerSession.Message, from sender: String) {
        guard !utterances.contains(where: { $0.id == message.id }) else { return }
        let source = languages.language(message.source)
        // Everybody reads their own language, even if the devices use different pairs.
        let target = source.id == first.id ? second : first
        let utterance = Utterance(
            originalText: message.original, sourceLanguage: source.id, targetLanguage: target.id, createdAt: message.date
        )
        utterance.id = message.id
        utterance.author = sender
        if message.target == target.id, !message.translation.isEmpty {
            utterance.apply(TranslationOutput(text: message.translation, engine: .onDevice, quality: .good))
            store(utterance)
            if prefs.autoSpeak { speak(utterance) }
        } else {
            store(utterance)
            translate(utterance)
        }
    }

    func retranslate(_ utterance: Utterance) {
        utterance.translationFailed = false
        notice = nil
        translate(utterance, speaks: false)
    }

    /// Translates everything again that failed, for example after a language pack was installed.
    func retryFailedTranslations() {
        notice = nil
        for utterance in utterances where utterance.translationFailed { retranslate(utterance) }
    }

    /// Fixes a sentence that was recognised in the wrong language.
    func switchLanguage(of utterance: Utterance) {
        guard let other = utterance.otherText, !other.isEmpty else { return }
        let source = utterance.sourceLanguage
        utterance.otherText = utterance.originalText
        utterance.originalText = other
        utterance.sourceLanguage = utterance.targetLanguage
        utterance.targetLanguage = source
        utterance.translatedText = ""
        if prefs.labelSpeakers, !prefs.mode.tracksVoices {
            utterance.speakerIndex = utterance.sourceLanguage == first.id ? 0 : 1
        }
        translate(utterance, speaks: false)
    }

    func editOriginal(of utterance: Utterance, to text: String) {
        guard !text.trimmed.isEmpty, text != utterance.originalText else { return }
        utterance.originalText = text.trimmed
        utterance.confidence = nil
        translate(utterance, speaks: false)
    }

    /// Saves a better translation and uses it for the same sentence from now on.
    func correct(_ utterance: Utterance, to text: String) {
        guard !text.trimmed.isEmpty else { return }
        utterance.apply(TranslationOutput(text: text.trimmed, engine: .memory, quality: .high))
        utterance.rating = 1
        history.remember(text, for: utterance.originalText, from: utterance.sourceLanguage, to: utterance.targetLanguage)
        history.save(utterance)
        translation.forgetCache()
        onChange?(.sentence(utterance))
    }

    func rate(_ utterance: Utterance, _ rating: Int) {
        utterance.rating = utterance.rating == rating ? 0 : rating
        history.save(utterance)
    }

    func toggleFavorite(_ utterance: Utterance) {
        utterance.isFavorite.toggle()
        history.save(utterance)
    }

    func assign(_ utterance: Utterance, toSpeaker index: Int) {
        utterance.speakerIndex = index
        history.save(utterance)
    }

    func delete(_ utterance: Utterance) {
        let id = utterance.id
        unlabelled.removeAll { $0.id == id }
        withAnimation { utterances.removeAll { $0.id == id } }
        onChange?(.draft)
        // The views let go of the sentence first, because reading a deleted one would crash.
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            history.delete(utterance)
        }
    }

    /// Ends the current conversation. It stays in the history.
    func startNewConversation() {
        withAnimation {
            utterances = []
            conversation = nil
        }
        tracker.reset()
        currentSpeaker = nil
        lastLanguage = nil
        notice = nil
        onChange?(.draft)
    }

    /// Continues a conversation from the history.
    func resume(_ conversation: Conversation) {
        startNewConversation()
        self.conversation = conversation
        utterances = conversation.sortedUtterances
        onChange?(.draft)
    }
}
