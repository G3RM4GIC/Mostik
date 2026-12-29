import SwiftUI

/// The main screen: languages at the top, original and translation in the middle, controls below.
struct LiveView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var selected: Utterance?
    @State private var showsPhrases = false
    @State private var showsSharing = false

    private var session: LiveSession { model.session }
    private var prefs: Preferences { model.settings.prefs }

    var body: some View {
        // Full live translation UI
        Text("Live Translation Screen")
    }
}
