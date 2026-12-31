import AVFAudio
import Foundation

/// Connects the microphone with the recognisers:
/// microphone → filter → pause detection → voice profile → one or two recognisers.
///
/// The work happens on one background queue; the callbacks arrive on the main actor.
final class SpeechPipeline: @unchecked Sendable {

    struct Configuration {
        var capture: AudioCapture.Settings
        var pauseLength: Double
        /// Leaves out silence. Saves energy, but may miss very quiet speech.
        var skipsSilence: Bool
        /// Measures voices so that speakers can be told apart.
        var profilesVoices: Bool
    }

    /// Loudness from 0 to 1 for the level meter, and whether somebody is speaking.
    @MainActor var onLevel: ((Double, Bool) -> Void)?
    /// Somebody stopped speaking. Contains the voice profile if there was enough speech.
    @MainActor var onPause: ((VoiceProfile?) -> Void)?
    @MainActor var onInterruption: ((AudioCapture.Interruption) -> Void)?

    private let capture = AudioCapture()
    private let queue = DispatchQueue(label: "mostik.speech-pipeline", qos: .userInitiated)

    // Everything below is only used on `queue`.
    private var engines: [any SpeechEngine] = []
    private var waiting: [AVAudioPCMBuffer] = []
    private var configuration: Configuration?
    private var detector = VoiceActivityDetector(sensitivity: 0.5, pauseLength: 0.9)
    private let extractor = VoiceProfileExtractor()
    private var isMuted = false
    private var silence = 0.0
    private var beforeSpeech: [AVAudioPCMBuffer] = []
    private var sinceLevelUpdate = 0.0

    init() {
        capture.onBuffer = { [weak self] buffer, level in
            guard let self else { return }
            self.queue.async { self.process(buffer, level: level) }
        }
        capture.onInterruption = { [weak self] interruption in
            guard let self else { return }
            Task { @MainActor in self.onInterruption?(interruption) }
        }
    }

    var isCapturing: Bool { capture.isRunning }

    // MARK: Control (main actor)

    /// Turns the microphone on. Sound is kept until `attach` provides a recogniser.
    @MainActor
    func start(_ configuration: Configuration) throws {
        queue.sync {
            self.configuration = configuration
            detector = VoiceActivityDetector(
                sensitivity: configuration.capture.sensitivity,
                pauseLength: configuration.pauseLength
            )
            engines = []
            waiting = []
            beforeSpeech = []
            silence = 0
            isMuted = false
            _ = extractor.finish()
        }
        try capture.start(configuration.capture)
    }

    @MainActor
    func attach(_ engines: [any SpeechEngine]) {
        queue.async {
            self.engines = engines
            for buffer in self.waiting { self.feed(buffer) }
            self.waiting = []
        }
    }

    /// Runs the action after all recorded sound has reached the recognisers.
    @MainActor
    func afterPendingAudio(_ action: @escaping @MainActor () -> Void) {
        queue.async {
            Task { @MainActor in action() }
        }
    }

    /// Ignores the microphone, for example while the app itself is speaking.
    @MainActor
    func setMuted(_ muted: Bool) {
        queue.async {
            guard self.isMuted != muted else { return }
            self.isMuted = muted
            self.beforeSpeech = []
        }
    }

    @MainActor
    func restartCapture() throws {
        try capture.restart()
    }

    /// Turns the microphone off but leaves the recognisers attached.
    @MainActor
    func stopCapture(releasingSession: Bool) {
        capture.stop(releasingSession: releasingSession)
    }

    @MainActor
    func detach() {
        queue.async {
            self.engines = []
            self.waiting = []
            self.beforeSpeech = []
        }
    }

    // MARK: Processing (audio queue)

    private func process(_ buffer: AVAudioPCMBuffer, level: Float) {
        guard let configuration else { return }
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        guard !isMuted else {
            reportLevel(-80, duration: duration)
            return
        }

        let event = detector.process(level: level, duration: duration)
        if configuration.profilesVoices, detector.isSpeaking { extractor.append(buffer) }
        deliver(buffer, duration: duration, skipsSilence: configuration.skipsSilence)
        reportLevel(level, duration: duration)

        if event == .paused {
            let profile = configuration.profilesVoices ? extractor.finish() : nil
            Task { @MainActor in self.onPause?(profile) }
        }
    }

    private func deliver(_ buffer: AVAudioPCMBuffer, duration: Double, skipsSilence: Bool) {
        silence = detector.isSpeaking ? 0 : silence + duration
        // Keep feeding for a moment after a pause, so the recogniser can finish its sentence.
        guard skipsSilence, silence > 1.5 else {
            for earlier in beforeSpeech { feed(earlier) }
            beforeSpeech.removeAll()
            feed(buffer)
            return
        }
        // Remember the last half second, because the first syllable comes before the detection.
        beforeSpeech.append(buffer)
        if beforeSpeech.count > 14 { beforeSpeech.removeFirst() }
    }

    private func feed(_ buffer: AVAudioPCMBuffer) {
        if engines.isEmpty {
            waiting.append(buffer)
            if waiting.count > 400 { waiting.removeFirst() }        // about 17 seconds
        } else {
            for engine in engines { engine.append(buffer) }
        }
    }

    private func reportLevel(_ level: Float, duration: Double) {
        sinceLevelUpdate += duration
        guard sinceLevelUpdate >= 0.08 else { return }
        sinceLevelUpdate = 0
        // Maps -60 dB … -10 dB to 0 … 1.
        let normalized = Double(min(1, max(0, (level + 60) / 50)))
        let isSpeaking = detector.isSpeaking && !isMuted
        Task { @MainActor in self.onLevel?(normalized, isSpeaking) }
    }
}
