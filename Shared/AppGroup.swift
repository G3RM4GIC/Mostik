import Foundation

/// The storage that the app shares with its widgets.
///
/// The identifier comes from `APP_GROUP_ID` in Config/Project.xcconfig.
/// Without a working App Group everything still runs; only the widgets stay generic.
enum AppGroup {
    static let identifier = (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String) ?? ""

    static let defaults: UserDefaults = {
        guard !identifier.isEmpty, let shared = UserDefaults(suiteName: identifier) else { return .standard }
        return shared
    }()
}

/// The small piece of state that widgets and the Apple Watch show.
struct SharedSnapshot: Codable, Equatable {
    var firstLanguage = "de"
    var secondLanguage = "ru"
    var isListening = false
    /// Only filled when the person allowed it in Settings > Privacy.
    var lastOriginal: String?
    var lastTranslation: String?
    var updatedAt = Date.distantPast

    private static let key = "snapshot.v1"

    static func load() -> SharedSnapshot {
        guard let data = AppGroup.defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(SharedSnapshot.self, from: data)
        else { return SharedSnapshot() }
        return snapshot
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        AppGroup.defaults.set(data, forKey: Self.key)
    }
}

/// Something that a widget, a control, Siri or a link asked the app to do.
///
/// Links look like `mostik://listen`.
enum PendingAction: String {
    case listen
    case stop
    case show
    case camera
    case phrases
    case type

    static let didChange = Notification.Name("PendingActionDidChange")
    private static let key = "pendingAction"

    init?(url: URL) {
        guard url.scheme == "mostik", let host = url.host() else { return nil }
        self.init(rawValue: host)
    }

    var url: URL { URL(string: "mostik://\(rawValue)")! }

    /// Stores the request and wakes the app if it is already running.
    func post() {
        AppGroup.defaults.set(rawValue, forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Returns the stored request once.
    static func take() -> PendingAction? {
        guard let raw = AppGroup.defaults.string(forKey: key) else { return nil }
        AppGroup.defaults.removeObject(forKey: key)
        return PendingAction(rawValue: raw)
    }
}
