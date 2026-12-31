import AVFAudio
import Foundation

enum AudioCaptureError: LocalizedError {
    case noMicrophone

    var errorDescription: String? {
        String(localized: "No microphone is available right now. Another app or a call may be using it.")
    }
}

/// Records from the built-in, wired, USB or Bluetooth microphone and hands on
/// clean mono buffers. Audio is never written to disk.
final class AudioCapture: @unchecked Sendable {

    struct Settings: Equatable {
        /// 0 for loud surroundings … 1 for quiet or distant voices.
        var sensitivity: Double
        var noiseFilter: Bool
        var preferredInputUID: String?
    }

    enum Interruption {
        case began
        case ended(shouldResume: Bool)
        case routeChanged
        case servicesReset
    }

    /// Called for every buffer on the audio thread. The level is in decibels below full scale.
    var onBuffer: ((AVAudioPCMBuffer, Float) -> Void)?
    /// Called on the main queue.
    var onInterruption: ((Interruption) -> Void)?

    private var engine: AVAudioEngine?
    private var observers: [NSObjectProtocol] = []
    private var settings: Settings?

    var isRunning: Bool { engine?.isRunning ?? false }

    func start(_ settings: Settings) throws {
        stopEngine()
        self.settings = settings
        try Self.activateSession(settings)

        let engine = AVAudioEngine()
        let input = engine.inputNode
        // Apple's voice processing removes steady noise and the echo of our own loudspeaker.
        // Some routes do not support it; recording then simply continues without it.
        if settings.noiseFilter, (try? input.setVoiceProcessingEnabled(true)) != nil {
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let processor = BufferProcessor(sampleRate: format.sampleRate, settings: settings)
        else { throw AudioCaptureError.noMicrophone }

        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self, let result = processor.process(buffer) else { return }
            self.onBuffer?(result.buffer, result.level)
        }
        _ = engine.mainMixerNode        // Voice processing needs an output in the same engine.
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        observe(engine)
    }

    /// Starts again with the same settings, for example after headphones were unplugged.
    func restart() throws {
        guard let settings else { return }
        try start(settings)
    }

    /// - Parameter releasingSession: Pass false while speech output is still playing.
    func stop(releasingSession: Bool) {
        stopEngine()
        settings = nil
        if releasingSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// Posted by iOS when a headset, hearing aid or external microphone comes or goes.
    static let routeDidChange = AVAudioSession.routeChangeNotification

    /// Microphones to choose from, including Bluetooth headsets and hearing devices.
    static func availableInputs() -> [AVAudioSessionPortDescription] {
        AVAudioSession.sharedInstance().availableInputs ?? []
    }

    /// True when sound goes to headphones or hearing aids, so the microphone cannot hear it.
    /// Bluetooth music devices do not count, because they may be loudspeakers.
    static var playsPrivately: Bool {
        let privatePorts: Set<AVAudioSession.Port> = [.headphones, .bluetoothHFP, .bluetoothLE]
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return !outputs.isEmpty && outputs.allSatisfy { privatePorts.contains($0.portType) }
    }

    /// Prepares the session for recording and playing at the same time.
    static func activateSession(_ settings: Settings) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: settings.noiseFilter ? .voiceChat : .default,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
        )
        // Without this, iOS mutes haptic feedback while the microphone is on.
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        if let uid = settings.preferredInputUID,
           let port = session.availableInputs?.first(where: { $0.uid == uid }) {
            try? session.setPreferredInput(port)
        }
    }

    private func stopEngine() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    private func observe(_ engine: AVAudioEngine) {
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch type {
            case .began:
                self?.onInterruption?(.began)
            case .ended:
                let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                self?.onInterruption?(.ended(shouldResume: options.contains(.shouldResume)))
            @unknown default:
                break
            }
        })

        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self, weak engine] _ in
            // Sent when the microphone changes. iOS has stopped the engine if a restart is needed.
            guard let engine, !engine.isRunning else { return }
            self?.onInterruption?(.routeChanged)
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.onInterruption?(.servicesReset)
        })
    }
}

/// Turns a hardware buffer into a filtered mono buffer. Used only on the audio thread.
private final class BufferProcessor: @unchecked Sendable {
    private let format: AVAudioFormat
    private let gain: Float
    private var filter: HighPassFilter?

    init?(sampleRate: Double, settings: AudioCapture.Settings) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return nil }
        self.format = format
        // The slider covers -10 dB to +10 dB around the natural level.
        let decibels = (settings.sensitivity - 0.5) * 20
        self.gain = Float(pow(10, decibels / 20))
        self.filter = settings.noiseFilter ? HighPassFilter(cutoff: 90, sampleRate: sampleRate) : nil
    }

    func process(_ buffer: AVAudioPCMBuffer) -> (buffer: AVAudioPCMBuffer, level: Float)? {
        let frames = Int(buffer.frameLength)
        guard frames > 0,
              let source = buffer.floatChannelData?[0],
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let target = output.floatChannelData?[0]
        else { return nil }
        output.frameLength = buffer.frameLength

        let step = buffer.stride
        var energy: Float = 0
        for index in 0..<frames {
            var sample = source[index * step]
            if filter != nil { sample = filter!.process(sample) }
            sample = max(-1, min(1, sample * gain))
            target[index] = sample
            energy += sample * sample
        }
        let rms = (energy / Float(frames)).squareRoot()
        return (output, 20 * log10(max(rms, 0.000_01)))
    }
}

/// Removes rumble, wind and handling noise below the human voice.
struct HighPassFilter {
    private let b0, b1, b2, a1, a2: Float
    private var x1: Float = 0
    private var x2: Float = 0
    private var y1: Float = 0
    private var y2: Float = 0

    init(cutoff: Double, sampleRate: Double) {
        // Second-order Butterworth filter.
        let omega = 2 * Double.pi * cutoff / sampleRate
        let alpha = sin(omega) / 2.0.squareRoot()
        let cosine = cos(omega)
        let a0 = 1 + alpha
        b0 = Float((1 + cosine) / 2 / a0)
        b1 = Float(-(1 + cosine) / a0)
        b2 = Float((1 + cosine) / 2 / a0)
        a1 = Float(-2 * cosine / a0)
        a2 = Float((1 - alpha) / a0)
    }

    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x
        y2 = y1
        y1 = y
        return y
    }
}
