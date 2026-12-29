import SwiftData
import SwiftUI

/// Mostik ("little bridge" in Russian): live translation for two people and two languages.
///
/// Where to find things:
/// • Models      data types and settings
/// • Services    microphone, speech recognition, translation, voice, history, sharing
/// • ViewModels  the logic behind the screens; `LiveSession` is the heart of the app
/// • Views       everything visible
/// • Shared      code used by the app and its widgets
@main
struct MostikApp: App {
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .modelContainer(model.history.container)
        }
    }
}
