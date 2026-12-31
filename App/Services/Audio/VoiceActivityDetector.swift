import Foundation

/// Notices when somebody starts speaking and when they pause.
///
/// It compares the loudness with a noise floor that adapts to the surroundings,
/// so it works in a quiet room and in a train station.
struct VoiceActivityDetector {
    enum Event: Equatable {
        case started
        case paused
    }

    /// 0 reacts only to loud, close speech … 1 also to quiet or distant speech.
    var sensitivity: Double
    /// Silence in seconds that counts as the end of a sentence.
    var pauseLength: Double

    private(set) var isSpeaking = false
    private(set) var noiseFloor: Float = -50
    private var speechTime = 0.0
    private var silenceTime = 0.0

    init(sensitivity: Double, pauseLength: Double) {
        self.sensitivity = min(max(sensitivity, 0), 1)
        self.pauseLength = max(pauseLength, 0.2)
    }

    /// How far speech must rise above the noise floor, in decibels.
    private var margin: Float { Float(16 - 11 * sensitivity) }
    /// Sounds below this level never count as speech.
    private var minimumLevel: Float { Float(-38 - 22 * sensitivity) }

    /// - Parameters:
    ///   - level: Loudness in decibels below full scale, for example -30.
    ///   - duration: Length of the measured audio in seconds.
    mutating func process(level: Float, duration: Double) -> Event? {
        let isLoud = level > max(noiseFloor + margin, minimumLevel)
        adaptNoiseFloor(to: level, duration: duration)

        if isLoud {
            speechTime += duration
            silenceTime = 0
            if !isSpeaking, speechTime >= 0.12 {
                isSpeaking = true
                return .started
            }
            return nil
        }

        silenceTime += duration
        if silenceTime > 0.25 { speechTime = 0 }
        if isSpeaking, silenceTime >= pauseLength {
            isSpeaking = false
            return .paused
        }
        return nil
    }

    private mutating func adaptNoiseFloor(to level: Float, duration: Double) {
        let level = max(level, -80)
        if level < noiseFloor {
            // Falls quickly when it gets quieter.
            noiseFloor += (level - noiseFloor) * Float(min(1, duration * 6))
        } else {
            // Rises slowly, and even more slowly while somebody speaks.
            let decibelsPerSecond: Float = isSpeaking ? 0.5 : 3
            noiseFloor = min(level, noiseFloor + decibelsPerSecond * Float(duration))
        }
        noiseFloor = min(noiseFloor, -25)
    }
}
