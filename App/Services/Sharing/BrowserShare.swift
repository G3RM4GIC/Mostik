import Foundation
import Observation

/// State of the browser broadcast for the views, and the content that is sent.
@MainActor
@Observable
final class BrowserShare {
    private(set) var state: BroadcastServer.State = .stopped
    private(set) var viewerCount = 0

    @ObservationIgnored private let server = BroadcastServer(
        title: (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Mostik") + " Live"
    )

    private struct Page: Encodable {
        struct Item: Encodable {
            var id: String
            var time: String
            var speaker: String?
            var original: String
            var translation: String
            var source: String
            var target: String
        }

        var listening: Bool
        var sentences: [Item]
        var draft: Item?
    }

    init() {
        server.onStateChange = { [weak self] state in
            guard let self else { return }
            MainActor.assumeIsolated { self.state = state }
        }
        server.onViewerCountChange = { [weak self] count in
            guard let self else { return }
            MainActor.assumeIsolated { self.viewerCount = count }
        }
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    func start(with session: LiveSession) {
        server.start()
        send(session)
    }

    func stop() {
        server.stop()
    }

    /// Call this whenever something changed. Does nothing while nobody can watch.
    func publish(_ session: LiveSession) {
        if state != .stopped { send(session) }
    }

    /// Sends the last sentences and what is being said right now.
    private func send(_ session: LiveSession) {
        let sentences = session.utterances.suffix(60).map { utterance in
            Page.Item(
                id: utterance.id.uuidString,
                time: utterance.createdAt.formatted(date: .omitted, time: .shortened),
                speaker: session.speakerLabel(for: utterance),
                original: utterance.originalText,
                translation: utterance.translatedText,
                source: utterance.sourceLanguage,
                target: utterance.targetLanguage
            )
        }
        var draft: Page.Item?
        if let language = session.draft.language, !session.draft.isEmpty {
            draft = Page.Item(
                id: "draft", time: "", speaker: nil,
                original: session.draft.original, translation: session.draft.translation,
                source: language.id, target: session.counterpart(of: language).id
            )
        }
        let page = Page(listening: session.phase == .listening, sentences: Array(sentences), draft: draft)
        if let data = try? JSONEncoder().encode(page) { server.publish(data) }
    }
}
