import AVFoundation
import Speech

/// Asks for access and reports the current state.
/// The texts of the system dialogs are in Config/App-Info.plist and InfoPlist.xcstrings.
enum Permissions {
    enum State {
        case granted, denied, notAsked
    }

    // MARK: Microphone

    static var microphone: State {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        case .undetermined: .notAsked
        @unknown default: .denied
        }
    }

    static func requestMicrophone() async -> Bool {
        switch microphone {
        case .granted: return true
        case .denied: return false
        case .notAsked: return await AVAudioApplication.requestRecordPermission()
        }
    }

    // MARK: Speech recognition

    static var speech: State {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .notAsked
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    static func requestSpeech() async -> Bool {
        switch speech {
        case .granted: return true
        case .denied: return false
        case .notAsked:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        }
    }

    // MARK: Camera

    static var camera: State {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    static func requestCamera() async -> Bool {
        switch camera {
        case .granted: return true
        case .denied: return false
        case .notAsked: return await AVCaptureDevice.requestAccess(for: .video)
        }
    }
}
