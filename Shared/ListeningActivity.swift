import ActivityKit
import AppIntents
import Foundation

/// Live Activity on the Lock Screen and in the Dynamic Island while the app listens.
/// On Apple Watch it appears in the Smart Stack by itself, without a watch app.
struct ListeningAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var isListening: Bool
        var latest: String
    }

    var firstLanguage: String
    var secondLanguage: String
    var startedAt: Date
}

/// Opens the app and starts listening. Used by Siri, Shortcuts, the Action button
/// and the control in Control Center.
struct StartListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Live Translation"
    static let description = IntentDescription("Opens the app and starts listening right away.")
    static let openAppWhenRun: Bool = true

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    func perform() async throws -> some IntentResult {
        PendingAction.listen.post()
        return .result()
    }
}

/// The stop button of the Live Activity. It runs inside the app without opening it.
struct StopListeningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Live Translation"
    static let description = IntentDescription("Stops listening.")

    func perform() async throws -> some IntentResult {
        PendingAction.stop.post()
        return .result()
    }
}
