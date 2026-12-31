import ActivityKit
import Foundation
import WatchConnectivity
import WidgetKit

/// Keeps everything outside the app up to date: widgets, Live Activity and Apple Watch.
@MainActor
final class SystemStatus {
    private let settings: AppSettings
    private let watch = WatchLink()
    private var activity: Activity<ListeningAttributes>?
    private var lastWidgetUpdate = Date.distantPast

    init(settings: AppSettings) {
        self.settings = settings
    }

    func listeningChanged(_ isListening: Bool) {
        if isListening { startActivity() } else { endActivity() }
        publish(isListening: isListening, latest: nil)
        WidgetCenter.shared.reloadAllTimelines()
        lastWidgetUpdate = Date()
    }

    func sentenceAdded(_ utterance: Utterance, isListening: Bool) {
        // Words only appear on the Lock Screen if the person allowed it in Settings > Privacy.
        if let activity, settings.prefs.widgetShowsLastTranslation {
            let text = utterance.translatedText.isEmpty ? utterance.originalText : utterance.translatedText
            let content = Self.content(isListening: isListening, latest: text)
            Task { await activity.update(content) }
        }
        publish(isListening: isListening, latest: utterance)
        // iOS limits widget updates, so do not ask for one after every sentence.
        if settings.prefs.widgetShowsLastTranslation, Date().timeIntervalSince(lastWidgetUpdate) > 30 {
            WidgetCenter.shared.reloadAllTimelines()
            lastWidgetUpdate = Date()
        }
    }

    /// Call this after the languages or the privacy settings changed.
    func settingsChanged(isListening: Bool) {
        publish(isListening: isListening, latest: nil)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Removes a Live Activity that survived a crash of the app.
    func cleanUp() {
        for old in Activity<ListeningAttributes>.activities where old.id != activity?.id {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func publish(isListening: Bool, latest: Utterance?) {
        let prefs = settings.prefs
        var snapshot = SharedSnapshot.load()
        snapshot.firstLanguage = prefs.firstLanguage
        snapshot.secondLanguage = prefs.secondLanguage
        snapshot.isListening = isListening
        if prefs.widgetShowsLastTranslation {
            if let latest {
                snapshot.lastOriginal = latest.originalText
                snapshot.lastTranslation = latest.translatedText
            }
        } else {
            snapshot.lastOriginal = nil
            snapshot.lastTranslation = nil
        }
        snapshot.updatedAt = Date()
        snapshot.save()
        watch.send(snapshot)
    }

    // MARK: Live Activity

    private func startActivity() {
        guard activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let prefs = settings.prefs
        let attributes = ListeningAttributes(
            firstLanguage: prefs.firstLanguage, secondLanguage: prefs.secondLanguage, startedAt: Date()
        )
        activity = try? Activity.request(attributes: attributes, content: Self.content(isListening: true, latest: ""))
    }

    private func endActivity() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(Self.content(isListening: false, latest: ""), dismissalPolicy: .immediate) }
    }

    private static func content(isListening: Bool, latest: String) -> ActivityContent<ListeningAttributes.ContentState> {
        ActivityContent(
            state: ListeningAttributes.ContentState(isListening: isListening, latest: String(latest.prefix(160))),
            staleDate: nil
        )
    }
}

/// Sends the status to the optional Apple Watch app. Does nothing if there is none.
private final class WatchLink: NSObject, WCSessionDelegate {
    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ snapshot: SharedSnapshot) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        try? session.updateApplicationContext(["snapshot": data])
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
