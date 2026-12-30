import Combine
import SwiftUI

/// The frame of the app: tabs on iPhone, a sidebar on iPad, and the full-screen views on top.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            LiveView()
                .tabItem { Label("Live", systemImage: "mic") }
            // other tabs
        }
    }
}
