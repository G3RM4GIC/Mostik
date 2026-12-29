import SwiftData
import SwiftUI

/// Mostik ("little bridge" in Russian): live translation for two people and two languages.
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
