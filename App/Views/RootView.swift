import Combine
import SwiftUI

/// The frame of the app: tabs on iPhone, a sidebar on iPad, and the full-screen views on top.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var bindable = model
        @Bindable var peers = model.peers

        ZStack {
            tabs
            // Full implementation continues in the project
        }
    }

    private var tabs: some View {
        TabView {
            LiveView()
                .tabItem { Label("Live", systemImage: "mic") }
            // other tabs...
        }
    }
}
