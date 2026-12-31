import Foundation
import Observation
import SwiftUI
import Translation

/// Whether something is ready for offline use.
enum PackState: Equatable {
    case installed
    /// Can be downloaded.
    case available
    case downloading
    case unsupported
}

enum TranslationFailure: LocalizedError {
    case packMissing(Language, Language)
    case unsupportedPair(Language, Language)
    case timedOut
    case cloud(String)

    var errorDescription: String? {
        switch self {
        case .packMissing(let source, let target):
            String(localized: "The language pack \(source.name) – \(target.name) is not installed yet.")
        case .unsupportedPair(let source, let target):
            String(localized: "iOS cannot translate from \(source.name) to \(target.name).")
        case .timedOut:
            String(localized: "The translation took too long. Please try again.")
        case .cloud(let message):
            message
        }
    }

    var suggestsDownload: Bool {
        if case .packMissing = self { return true }
        return false
    }
}

/// Translates on the device with Apple's Translation framework.
@MainActor
final class AppleTranslator {
    /// `fast` uses the classic models. `precise` uses Apple Intelligence where the iPhone
    /// and the language support it (iOS 26.4 or later) and the classic models otherwise.
    enum Fidelity: String {
        case fast, precise
    }

    private struct PairStatus {
        var state: PackState
        /// Only the Apple Intelligence model is installed for this pair.
        var needsPrecise = false
        var checkedAt = Date()
    }

    let bridge = TranslationBridge()
    private var sessions: [String: TranslationSession] = [:]
    private var statuses: [String: PairStatus] = [:]

    /// From iOS 26.4 on, ranges of a text can be excluded from translation.
    static var supportsProtectedText: Bool {
        if #available(iOS 26.4, *) { return true }
        return false
    }

    // MARK: Availability

    func state(from source: Language, to target: Language) async -> PackState {
        await status(from: source, to: target).state
    }

    /// Forgets what is known about installed packs, for example after a download.
    func refreshAvailability() {
        statuses.removeAll()
        sessions.removeAll()
    }

    private func status(from source: Language, to target: Language) async -> PairStatus {
        let key = "\(source.id)>\(target.id)"
        if let known = statuses[key] {
            let lifetime: TimeInterval = known.state == .installed ? 300 : 5
            if Date().timeIntervalSince(known.checkedAt) < lifetime { return known }
        }
        let answer = await LanguageAvailability().status(from: source.localeLanguage, to: target.localeLanguage)
        var status = PairStatus(state: Self.packState(answer))
        if status.state != .installed, #available(iOS 26.4, *) {
            let precise = await LanguageAvailability(preferredStrategy: .highFidelity)
                .status(from: source.localeLanguage, to: target.localeLanguage)
            if precise == .installed { status = PairStatus(state: .installed, needsPrecise: true) }
        }
        statuses[key] = status
        return status
    }

    private static func packState(_ status: LanguageAvailability.Status) -> PackState {
        switch status {
        case .installed: .installed
        case .supported: .available
        case .unsupported: .unsupported
        @unknown default: .unsupported
        }
    }

    // MARK: Translation

    func translate(
        _ segments: [TextSegment], from source: Language, to target: Language, fidelity: Fidelity
    ) async throws -> String {
        let pair = await status(from: source, to: target)
        switch pair.state {
        case .installed: break
        case .available, .downloading: throw TranslationFailure.packMissing(source, target)
        case .unsupported: throw TranslationFailure.unsupportedPair(source, target)
        }

        let plain = segments.map(\.text).joined()
        guard #available(iOS 26.0, *) else {
            // iOS 18 only hands out sessions through a SwiftUI view, see `TranslationHost`.
            return try await bridge.translate(plain, from: source, to: target)
        }

        let wanted = pair.needsPrecise ? Fidelity.precise : fidelity
        let key = "\(source.id)>\(target.id)#\(wanted.rawValue)"
        let session = sessions[key] ?? Self.makeSession(from: source, to: target, fidelity: wanted)
        sessions[key] = session
        do {
            if #available(iOS 26.4, *), segments.contains(where: \.isProtected) {
                return try await session.translate(Self.attributed(segments)).targetText
            }
            return try await session.translate(plain).targetText
        } catch {
            sessions[key] = nil         // Start fresh next time.
            throw error
        }
    }

    @available(iOS 26.0, *)
    private static func makeSession(from source: Language, to target: Language, fidelity: Fidelity) -> TranslationSession {
        if #available(iOS 26.4, *) {
            return TranslationSession(
                installedSource: source.localeLanguage,
                target: target.localeLanguage,
                preferredStrategy: fidelity == .precise ? .highFidelity : .lowLatency
            )
        }
        return TranslationSession(installedSource: source.localeLanguage, target: target.localeLanguage)
    }

    @available(iOS 26.4, *)
    private static func attributed(_ segments: [TextSegment]) -> AttributedString {
        var result = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            if segment.isProtected { piece.skipsTranslation = true }
            result += piece
        }
        return result
    }
}

// MARK: - iOS 18

/// Passes texts to sessions that live inside an invisible view.
/// Only needed on iOS 18, where sessions cannot be created in code.
@MainActor
@Observable
final class TranslationBridge {
    struct Channel: Identifiable {
        let id: String
        let configuration: TranslationSession.Configuration
    }

    private(set) var channels: [Channel] = []
    @ObservationIgnored private var queues: [String: TranslationQueue] = [:]

    func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
        let id = "\(source.id)>\(target.id)"
        let queue: TranslationQueue
        if let existing = queues[id] {
            queue = existing
        } else {
            queue = TranslationQueue()
            queues[id] = queue
            channels.append(Channel(
                id: id,
                configuration: TranslationSession.Configuration(source: source.localeLanguage, target: target.localeLanguage)
            ))
        }

        return try await withCheckedThrowingContinuation { continuation in
            let job = TranslationJob(text: text, continuation: continuation)
            queue.submit(job)
            Task {
                try? await Task.sleep(for: .seconds(12))
                job.finish(.failure(TranslationFailure.timedOut))
            }
        }
    }

    func serve(_ id: String, with session: TranslationSession) async {
        await queues[id]?.run(with: session)
    }
}

@MainActor
private final class TranslationJob {
    let text: String
    private var continuation: CheckedContinuation<String, Error>?

    init(text: String, continuation: CheckedContinuation<String, Error>) {
        self.text = text
        self.continuation = continuation
    }

    var isOpen: Bool { continuation != nil }

    /// Answers once; later calls do nothing.
    func finish(_ result: Result<String, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

@MainActor
private final class TranslationQueue {
    private var jobs: [TranslationJob] = []
    private var signal: AsyncStream<Void>.Continuation?

    func submit(_ job: TranslationJob) {
        jobs.append(job)
        signal?.yield()
    }

    /// Runs as long as the hosting view exists. iOS crashes the app if a session is used after that.
    func run(with session: TranslationSession) async {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        signal = continuation
        continuation.yield()            // Work on everything that is already waiting.
        for await _ in stream {
            while !Task.isCancelled, !jobs.isEmpty {
                let job = jobs.removeFirst()
                guard job.isOpen else { continue }
                do {
                    job.finish(.success(try await session.translate(job.text).targetText))
                } catch {
                    job.finish(.failure(error))
                }
            }
        }
    }
}

/// The invisible view that provides translation sessions on iOS 18.
/// It sits behind the whole interface (see `RootView`) and must never leave the screen.
struct TranslationHost: View {
    let bridge: TranslationBridge

    var body: some View {
        ZStack {
            ForEach(bridge.channels) { channel in
                Color.clear
                    .translationTask(channel.configuration) { session in
                        await bridge.serve(channel.id, with: session)
                    }
            }
        }
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
