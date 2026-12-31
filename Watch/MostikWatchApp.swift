import Observation
import SwiftUI
import WatchConnectivity
import WidgetKit

/// Optional Apple Watch app. It only shows whether the iPhone is listening and the last translation.
/// It is not part of the iPhone app by default; the README explains how to switch it on.
@main
struct MostikWatchApp: App {
    @State private var link = PhoneLink()

    var body: some Scene {
        WindowGroup {
            StatusView(snapshot: link.snapshot)
        }
    }
}

struct StatusView: View {
    let snapshot: SharedSnapshot

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text(snapshot.isListening ? "Listening" : "Paused")
                } icon: {
                    Image(systemName: snapshot.isListening ? "waveform" : "pause.circle")
                }
                .font(.headline)
                .foregroundStyle(snapshot.isListening ? Color.green : Color.secondary)
                Text(verbatim: "\(snapshot.firstLanguage.prefix(2).uppercased()) ⇄ \(snapshot.secondLanguage.prefix(2).uppercased())")
                if let translation = snapshot.lastTranslation, !translation.isEmpty {
                    Text(verbatim: translation).font(.title3).foregroundStyle(.orange)
                } else {
                    Text("Start the translation on your iPhone.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Receives the status from the iPhone and passes it on to the complication.
@MainActor
@Observable
final class PhoneLink: NSObject {
    private(set) var snapshot = SharedSnapshot.load()

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func apply(_ data: Data?) {
        guard let data, let received = try? JSONDecoder().decode(SharedSnapshot.self, from: data) else { return }
        received.save()
        snapshot = received
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext["snapshot"] as? Data
        Task { @MainActor in self.apply(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext["snapshot"] as? Data
        Task { @MainActor in self.apply(data) }
    }
}
