import SwiftUI
import UIKit

/// Full-screen views that are meant for the other person.
struct StageView: View {
    let stage: Stage

    var body: some View {
        Group {
            switch stage {
            case .show: ShowView()
            case .faceToFace: FaceToFaceView()
            }
        }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .onAppear { ScreenBrightness.raise() }
        .onDisappear { ScreenBrightness.restore() }
        .accessibilityAddTraits(.isModal)
    }
}

/// Makes the display easier to read from a distance and restores the old value afterwards.
@MainActor
private enum ScreenBrightness {
    private static var previous: CGFloat?

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    static func raise() {
        guard let screen, previous == nil else { return }
        previous = screen.brightness
        screen.brightness = max(screen.brightness, 0.9)
    }

    static func restore() {
        if let previous { screen?.brightness = previous }
        previous = nil
    }
}

// MARK: - Show to the other person

/// Only the translation: black and white, as large as the screen allows.
struct ShowView: View {
    @Environment(AppModel.self) private var model
    @State private var isUpsideDown = false
    @State private var isInverted = false
    @State private var showsControls = true

    private var session: LiveSession { model.session }
    private var backdrop: Color { isInverted ? .white : .black }
    private var ink: Color { isInverted ? .black : .white }

    private var text: String {
        if !session.draft.translation.isEmpty { return session.draft.translation }
        return session.utterances.last?.translatedText ?? ""
    }

    private var language: Language {
        if let spoken = session.draft.language { return session.counterpart(of: spoken) }
        if let last = session.utterances.last { return model.languages.language(last.targetLanguage) }
        return session.second
    }

    var body: some View {
        ZStack {
            backdrop.ignoresSafeArea()
            content
                .padding(24)
                .rotationEffect(.degrees(isUpsideDown ? 180 : 0))
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { showsControls.toggle() } }
        }
        .safeAreaInset(edge: .bottom) {
            if showsControls { controls }
        }
        .animation(.easeInOut(duration: 0.25), value: isUpsideDown)
        .accessibilityAction(.escape) { model.stage = nil }
    }

    @ViewBuilder
    private var content: some View {
        if text.isEmpty {
            Text("The translation appears here in large letters.")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(ink.opacity(0.7))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if text.count <= 220 {
            // Shrinks from a huge size until everything fits.
            Text(verbatim: text)
                .font(.system(size: 150, weight: .bold))
                .minimumScaleFactor(0.14)
                .foregroundStyle(ink)
                .multilineTextAlignment(language.isRightToLeft ? .trailing : .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: language.isRightToLeft ? .trailing : .leading)
        } else {
            ScrollView {
                Text(verbatim: text)
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(ink)
                    .textDirection(of: language)
            }
            .defaultScrollAnchor(.bottom)
        }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            control("Close", symbol: "xmark") { model.stage = nil }
            control("Turn around", symbol: "rotate.right") { isUpsideDown.toggle() }
            MicrophoneButton(size: 60)
            control("Invert colours", symbol: "circle.lefthalf.filled") { isInverted.toggle() }
            control("Speak", symbol: "speaker.wave.2.fill") {
                if model.voice.isSpeaking { model.voice.stop() } else { model.voice.speak(text, in: language) }
            }
            .disabled(text.isEmpty)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12)
        .background(ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 30))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func control(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

// MARK: - Face to face

/// The phone lies between two people. Each half is turned towards its reader
/// and has its own microphone button, so the language is always clear.
struct FaceToFaceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            FaceToFaceHalf(side: .second)
                .rotationEffect(.degrees(180))
            Button {
                model.session.stop()
                model.stage = nil
            } label: {
                Label("Close", systemImage: "xmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.title)
                    .foregroundStyle(.white, .black.opacity(0.45))
                    .frame(width: 60, height: 44)
            }
            .frame(maxWidth: .infinity)
            .background(Color.black)
            FaceToFaceHalf(side: .first)
        }
        .background(Color.black.ignoresSafeArea())
        .accessibilityAction(.escape) { model.stage = nil }
    }
}

private struct FaceToFaceHalf: View {
    @Environment(AppModel.self) private var model
    let side: LanguageChoice

    private var session: LiveSession { model.session }
    private var language: Language { side == .first ? session.first : session.second }
    private var color: Color { side == .first ? Theme.original : Theme.translation }

    /// What this person should read: always text in their own language.
    private var text: String {
        if let spoken = session.draft.language, !session.draft.isEmpty {
            return spoken == language ? session.draft.original : session.draft.translation
        }
        guard let last = session.utterances.last else { return "" }
        if last.sourceLanguage == language.id { return last.originalText }
        return last.targetLanguage == language.id ? last.translatedText : ""
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(verbatim: language.nativeName)
                .font(.headline)
                .foregroundStyle(color)
            ZStack {
                if text.isEmpty {
                    Image(systemName: "mic.badge.plus")
                        .font(.system(size: 44))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                } else {
                    Text(verbatim: text)
                        .font(.system(size: 64, weight: .semibold))
                        .minimumScaleFactor(0.25)
                        .textDirection(of: language)
                        .contentTransition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            MicrophoneButton(size: 64, side: side, color: color)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 28))
        .padding(8)
        .environment(\.locale, language.locale)
    }
}
