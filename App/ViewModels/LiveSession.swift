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
        Notice(symbol: "mic.slash", message: "Microphone access denied")
    }
}

/// The heart of the live translation session.
@MainActor
@Observable
final class LiveSession {
    // Full implementation continues
}
