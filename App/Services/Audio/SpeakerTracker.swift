import Accelerate
import AVFAudio
import Foundation

/// A rough fingerprint of a voice: its pitch and the balance of its frequencies.
/// It only exists in memory during a session and cannot identify a person.
struct VoiceProfile: Equatable, Sendable {
    /// Median pitch as log2 of the frequency, so one octave equals 1.
    var pitch: Double
    /// Average energy per frequency band in decibels, with the overall loudness removed.
    var bands: [Double]
}

/// Labels voices as speaker 1, 2, 3 … by comparing their profiles.
///
/// iOS offers no public interface for telling speakers apart, so this is a simple estimate.
/// It works best with clearly different voices that do not talk at the same time.
struct SpeakerTracker {
    private struct Speaker {
        var profile: VoiceProfile
        var samples: Int
    }

    var maximumSpeakers: Int
    /// Raise this value if one person is split into several speakers.
    var threshold = 1.6

    private var speakers: [Speaker] = []
    private(set) var lastSpeaker = 0

    init(maximumSpeakers: Int) {
        self.maximumSpeakers = max(1, maximumSpeakers)
    }

    var speakerCount: Int { speakers.count }

    /// Returns the zero-based number of the most likely speaker and learns from the profile.
    mutating func identify(_ profile: VoiceProfile) -> Int {
        let ranked = speakers.indices
            .map { (index: $0, distance: Self.distance(speakers[$0].profile, profile)) }
            .min { $0.distance < $1.distance }

        if let best = ranked, best.distance < threshold || speakers.count >= maximumSpeakers {
            // Only learn from a good match, so a wrong guess does not blur the voice.
            if best.distance < threshold { learn(profile, for: best.index) }
            lastSpeaker = best.index
        } else {
            speakers.append(Speaker(profile: profile, samples: 1))
            lastSpeaker = speakers.count - 1
        }
        return lastSpeaker
    }

    mutating func reset() {
        speakers.removeAll()
        lastSpeaker = 0
    }

    static func distance(_ a: VoiceProfile, _ b: VoiceProfile) -> Double {
        let pitchDistance = abs(a.pitch - b.pitch) / 0.25
        guard a.bands.count == b.bands.count, !a.bands.isEmpty else { return pitchDistance }
        let squares = zip(a.bands, b.bands).map { ($0 - $1) * ($0 - $1) }
        let bandDistance = (squares.reduce(0, +) / Double(squares.count)).squareRoot() / 4
        return pitchDistance + bandDistance
    }

    private mutating func learn(_ profile: VoiceProfile, for index: Int) {
        speakers[index].samples += 1
        let weight = max(0.12, 1 / Double(speakers[index].samples))
        var known = speakers[index].profile
        known.pitch += (profile.pitch - known.pitch) * weight
        for band in known.bands.indices where profile.bands.indices.contains(band) {
            known.bands[band] += (profile.bands[band] - known.bands[band]) * weight
        }
        speakers[index].profile = known
    }
}

/// Collects a `VoiceProfile` while somebody speaks. Not thread-safe; used on the audio queue only.
final class VoiceProfileExtractor {
    private static let frameSize = 2048
    private static let half = 1024
    private static let log2Size: vDSP_Length = 11
    private static let bandCount = 18

    private let setup: FFTSetup?
    private var window = [Float](repeating: 0, count: VoiceProfileExtractor.frameSize)
    private var pending: [Float] = []
    private var bandSums = [Double](repeating: 0, count: VoiceProfileExtractor.bandCount)
    private var pitches: [Double] = []

    init() {
        setup = vDSP_create_fftsetup(VoiceProfileExtractor.log2Size, FFTRadix(kFFTRadix2))
        vDSP_hann_window(&window, vDSP_Length(VoiceProfileExtractor.frameSize), Int32(vDSP_HANN_NORM))
    }

    deinit {
        if let setup { vDSP_destroy_fftsetup(setup) }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        pending.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
        while pending.count >= Self.frameSize {
            analyse(Array(pending[0..<Self.frameSize]), sampleRate: buffer.format.sampleRate)
            pending.removeFirst(Self.frameSize)
        }
    }

    /// Returns the profile of everything since the last call, or nil if there was too little speech.
    func finish() -> VoiceProfile? {
        defer {
            pending.removeAll(keepingCapacity: true)
            pitches.removeAll(keepingCapacity: true)
            bandSums = [Double](repeating: 0, count: Self.bandCount)
        }
        guard pitches.count >= 8 else { return nil }
        let averages = bandSums.map { $0 / Double(pitches.count) }
        let mean = averages.reduce(0, +) / Double(averages.count)
        let median = pitches.sorted()[pitches.count / 2]
        return VoiceProfile(pitch: median, bands: averages.map { $0 - mean })
    }

    private func analyse(_ frame: [Float], sampleRate: Double) {
        guard let setup else { return }
        var energy: Float = 0
        vDSP_measqv(frame, 1, &energy, vDSP_Length(frame.count))
        // Only voiced sounds say something about a voice; skip pauses and hissing.
        guard energy > 0.000_01, let pitch = Self.pitch(of: frame, sampleRate: sampleRate) else { return }
        pitches.append(pitch)

        var windowed = [Float](repeating: 0, count: Self.frameSize)
        vDSP_vmul(frame, 1, window, 1, &windowed, 1, vDSP_Length(Self.frameSize))
        var real = [Float](repeating: 0, count: Self.half)
        var imaginary = [Float](repeating: 0, count: Self.half)
        var power = [Float](repeating: 0, count: Self.half)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                guard let realBase = realPointer.baseAddress, let imaginaryBase = imaginaryPointer.baseAddress else { return }
                var split = DSPSplitComplex(realp: realBase, imagp: imaginaryBase)
                windowed.withUnsafeBufferPointer { source in
                    guard let base = source.baseAddress else { return }
                    base.withMemoryRebound(to: DSPComplex.self, capacity: Self.half) { complex in
                        vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(Self.half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(Self.half))
            }
        }

        // Logarithmic bands from 120 Hz to 6 kHz, similar to human hearing.
        let lowest = 120.0
        let highest = min(6000, sampleRate / 2 * 0.95)
        let binWidth = sampleRate / Double(Self.frameSize)
        for band in 0..<Self.bandCount {
            let lower = lowest * pow(highest / lowest, Double(band) / Double(Self.bandCount))
            let upper = lowest * pow(highest / lowest, Double(band + 1) / Double(Self.bandCount))
            let first = min(Self.half - 1, max(1, Int(lower / binWidth)))
            let last = min(Self.half - 1, max(first, Int(upper / binWidth)))
            var sum: Float = 0
            for bin in first...last { sum += power[bin] }
            bandSums[band] += 10 * log10(Double(sum) / Double(last - first + 1) + 1e-9)
        }
    }

    /// Finds the pitch between 70 and 400 Hz by comparing the signal with itself.
    static func pitch(of frame: [Float], sampleRate: Double) -> Double? {
        let factor = max(1, Int((sampleRate / 8000).rounded()))
        let rate = sampleRate / Double(factor)
        let count = frame.count / factor
        var signal = [Float](repeating: 0, count: count)
        for index in 0..<count {
            var sum: Float = 0
            for offset in 0..<factor { sum += frame[index * factor + offset] }
            signal[index] = sum / Float(factor)
        }

        let shortest = max(2, Int(rate / 400))
        let longest = min(Int(rate / 70), count / 2)
        guard longest > shortest else { return nil }
        let span = count - longest

        var scores = [Float](repeating: 0, count: longest + 1)
        var best: Float = 0
        for lag in shortest...longest {
            var cross: Float = 0
            var first: Float = 0
            var second: Float = 0
            for index in 0..<span {
                let a = signal[index]
                let b = signal[index + lag]
                cross += a * b
                first += a * a
                second += b * b
            }
            let score = cross / max((first * second).squareRoot(), 1e-9)
            scores[lag] = score
            best = max(best, score)
        }
        guard best > 0.5 else { return nil }

        // The first strong peak is the pitch; later ones are its multiples.
        for lag in shortest...longest where scores[lag] >= best * 0.88 {
            let previous = lag > shortest ? scores[lag - 1] : 0
            let next = lag < longest ? scores[lag + 1] : 0
            if scores[lag] >= previous, scores[lag] >= next { return log2(rate / Double(lag)) }
        }
        return nil
    }
}
