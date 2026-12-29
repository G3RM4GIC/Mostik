import Foundation

/// The storage that the app shares with its widgets.
///
/// The identifier comes from `APP_GROUP_ID` in Config/Project.xcconfig.
/// Without a working App Group everything still runs; only the widgets stay generic.
enum AppGroup {
    static let identifier = (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String) ?? ""

    static let defaults: UserDefaults? = {
        guard !identifier.isEmpty else { return nil }
        return UserDefaults(suiteName: identifier)
    }()
}
