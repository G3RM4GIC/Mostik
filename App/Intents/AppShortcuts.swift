import AppIntents
import Foundation

/// Languages offered in the Shortcuts app.
/// To add one, add a case with its code and a name below.
enum ShortcutLanguage: String, AppEnum {
    case german = "de"
    case russian = "ru"
    case english = "en"
    case ukrainian = "uk"
    case polish = "pl"
    case turkish = "tr"
    case arabic = "ar"
    case french = "fr"
    case spanish = "es"
    case italian = "it"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Language"

    static let caseDisplayRepresentations: [ShortcutLanguage: DisplayRepresentation] = [
        .german: "German",
        .russian: "Russian",
        .english: "English",
        .ukrainian: "Ukrainian",
        .polish: "Polish",
        .turkish: "Turkish",
        .arabic: "Arabic",
        .french: "French",
        .spanish: "Spanish",
        .italian: "Italian"
    ]
}

/// Translates text in a shortcut, without opening the app.
struct TranslateTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate Text"
    static let description = IntentDescription("Translates text on this device and returns the result.")

    @Parameter(title: "Text")
    var text: String

    @Parameter(title: "From", default: .german)
    var source: ShortcutLanguage

    @Parameter(title: "To", default: .russian)
    var target: ShortcutLanguage

    static var parameterSummary: some ParameterSummary {
        Summary("Translate \(\.$text) from \(\.$source) to \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let model = AppModel.shared
        let output = try await model.translation.translate(
            text,
            from: model.languages.language(source.rawValue),
            to: model.languages.language(target.rawValue)
        )
        return .result(value: output.text, dialog: "\(output.text)")
    }
}

/// Opens the large view for the other person.
struct ShowTranslationIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Translation Large"
    static let description = IntentDescription("Opens the app and shows the last translation in large letters.")
    static let openAppWhenRun: Bool = true

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    func perform() async throws -> some IntentResult {
        PendingAction.show.post()
        return .result()
    }
}

/// Opens the camera translation.
struct OpenCameraIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate with the Camera"
    static let description = IntentDescription("Opens the camera to translate signs and menus.")
    static let openAppWhenRun: Bool = true

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    func perform() async throws -> some IntentResult {
        PendingAction.camera.post()
        return .result()
    }
}

/// Phrases for Siri. They appear automatically in the Shortcuts app and in Spotlight.
/// Siri compares them in the language of the device, so German and Russian are listed as well.
struct MostikShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartListeningIntent(),
            phrases: [
                "Start \(.applicationName)",
                "Translate with \(.applicationName)",
                "Starte \(.applicationName)",
                "Übersetze mit \(.applicationName)",
                "Запусти \(.applicationName)",
                "Переводи с \(.applicationName)"
            ],
            shortTitle: "Start Live Translation",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: ShowTranslationIntent(),
            phrases: [
                "Show the translation in \(.applicationName)",
                "Zeige die Übersetzung in \(.applicationName)",
                "Покажи перевод в \(.applicationName)"
            ],
            shortTitle: "Show Translation Large",
            systemImageName: "arrow.up.left.and.arrow.down.right"
        )
        AppShortcut(
            intent: OpenCameraIntent(),
            phrases: [
                "Open the camera in \(.applicationName)",
                "Öffne die Kamera in \(.applicationName)",
                "Открой камеру в \(.applicationName)"
            ],
            shortTitle: "Translate with the Camera",
            systemImageName: "camera.viewfinder"
        )
    }
}
