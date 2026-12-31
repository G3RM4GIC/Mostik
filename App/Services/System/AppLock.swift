import Foundation
import LocalAuthentication
import Observation

/// Protects the history with Face ID, Touch ID or the device passcode.
@MainActor
@Observable
final class AppLock {
    private(set) var isUnlocked = false
    @ObservationIgnored private var leftAt: Date?

    /// The name and symbol of what this device uses.
    static var method: (name: String, symbol: String) {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return ("Face ID", "faceid")
        case .touchID: return ("Touch ID", "touchid")
        case .opticID: return ("Optic ID", "opticid")
        default: return (String(localized: "Passcode"), "lock")
        }
    }

    /// False if the device has no passcode, because then there is nothing to check.
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    @discardableResult
    func unlock() async -> Bool {
        guard Self.isAvailable else {
            isUnlocked = true
            return true
        }
        let context = LAContext()
        let reason = String(localized: "Unlock your saved conversations.")
        let isAllowed = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        isUnlocked = isAllowed
        return isAllowed
    }

    func lock() {
        isUnlocked = false
    }

    /// Locks again after the app was in the background for a minute.
    func appDidLeave() {
        leftAt = Date()
    }

    func appDidReturn() {
        if let leftAt, Date().timeIntervalSince(leftAt) > 60 { isUnlocked = false }
        leftAt = nil
    }
}
