import SwiftUI
import UIKit

// MARK: - Status

/// Shows at a glance whether texts stay on the device.
struct StatusChip: View {
    @Environment(AppModel.self) private var model
    @State private var showsDetails = false

    var body: some View {
        Button { showsDetails = true } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(usesCloud ? Theme.translation : Color.primary)
        }
        .accessibilityLabel(Text("Status: \(title)"))
        .accessibilityHint(Text("Shows where your texts are processed."))
        .popover(isPresented: $showsDetails) {
            details
                .padding(20)
                .frame(idealWidth: 320)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var usesCloud: Bool { model.translation.usesCloud }

    private var title: String {
        if usesCloud { return String(localized: "Cloud") }
        return model.network.isOnline ? String(localized: "On device") : String(localized: "Offline")
    }

    private var symbol: String {
        if usesCloud { return "cloud.fill" }
        return model.network.isOnline ? "lock.iphone" : "wifi.slash"
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(usesCloud ? "Finished sentences go to DeepL" : "Everything stays on this device")
                .font(.headline)
            Text(usesCloud
                 ? "Speech recognition still runs on this device. Only the recognised text is sent for translation."
                 : "Speech recognition, translation and voice output work without internet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let problem = model.translation.cloudProblem, model.settings.prefs.cloudEnabled {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
    }
}

/// One to three bars for the estimated quality of a translation.
struct QualityBars: View {
    let quality: TranslationQuality

    var body: some View {
        if quality != .unknown {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(1..<4, id: \.self) { bar in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(bar <= quality.rawValue ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
                        .frame(width: 3, height: CGFloat(3 + bar * 3))
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: quality.title))
        }
    }
}

struct NoticeBanner: View {
    @Environment(AppModel.self) private var model
    let notice: Notice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: notice.symbol).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: notice.message)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                switch notice.action {
                case .none:
                    EmptyView()
                case .openSettings:
                    Button("Open iOS Settings") { SystemSettings.open() }
                        .font(.subheadline.weight(.semibold))
                case .openLanguagePacks:
                    Button("Show language packs") { model.showsLanguagePacks = true }
                        .font(.subheadline.weight(.semibold))
                }
            }
            Spacer(minLength: 0)
            Button {
                withAnimation { model.session.notice = nil }
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold))
            }
            .accessibilityLabel(Text("Close message"))
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

enum SystemSettings {
    @MainActor
    static func open() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Microphone button

/// Starts and stops listening. In "Hold to talk" mode it listens while it is pressed.
/// VoiceOver users always toggle with a double tap, because holding is not possible there.
struct MicrophoneButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var isPressed = false
    var size: CGFloat = 76
    /// Listens for one side only, in the face-to-face mode.
    var side: LanguageChoice?
    var color = Color.accentColor

    private var session: LiveSession { model.session }

    /// In the face-to-face mode only the button of the speaking side lights up.
    private var isOn: Bool {
        guard session.isActive else { return false }
        return side == nil || session.activeSide == side
    }

    var body: some View {
        Group {
            if model.settings.prefs.inputMode == .pushToTalk {
                face.gesture(holdGesture)
            } else {
                Button(action: toggle) { face }.buttonStyle(.plain)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(isOn ? "Stop listening" : "Start listening"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
    }

    private var face: some View {
        ZStack {
            if isOn, !reducesMotion {
                Circle()
                    .fill(color.opacity(0.22))
                    .frame(width: size, height: size)
                    .scaleEffect(1 + session.level * 0.45)
                    .animation(.easeOut(duration: 0.12), value: session.level)
            }
            Circle()
                .fill(isOn ? Color.red : color)
                .frame(width: size, height: size)
            if session.phase == .preparing, isOn {
                ProgressView().tint(.white).controlSize(.large)
            } else {
                Image(systemName: isOn && model.settings.prefs.inputMode == .continuous ? "stop.fill" : "mic.fill")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size * 1.3, height: size * 1.3)
        .contentShape(Circle())
    }

    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !isPressed else { return }
                isPressed = true
                if let side { session.listen(to: side) } else { session.start() }
            }
            .onEnded { _ in
                isPressed = false
                session.stop()
            }
    }

    private func toggle() {
        if let side { session.listen(to: side) } else { session.toggle() }
    }
}

// MARK: - Text helpers

enum TextHighlighter {
    /// Marks one word, for example the word being spoken.
    static func attributed(_ text: String, highlight range: NSRange?, color: Color) -> AttributedString {
        var result = AttributedString(text)
        guard let range, range.length > 0, let bounds = Range(range, in: text),
              let lower = AttributedString.Index(bounds.lowerBound, within: result),
              let upper = AttributedString.Index(bounds.upperBound, within: result),
              lower < upper
        else { return result }
        result[lower..<upper].swiftUI.backgroundColor = color.opacity(0.28)
        return result
    }

    /// The range of the last word, which is the newest one while somebody speaks.
    static func lastWord(in text: String) -> NSRange? {
        var range: Range<String.Index>?
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .reverse]) { _, word, _, stop in
            range = word
            stop = true
        }
        return range.map { NSRange($0, in: text) }
    }
}

extension View {
    /// Aligns text for languages that are written from right to left.
    func textDirection(of language: Language) -> some View {
        self
            .multilineTextAlignment(language.isRightToLeft ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: language.isRightToLeft ? .trailing : .leading)
    }

    /// Glass on iOS 26 and later, blurred material before.
    @ViewBuilder
    func floatingBar(cornerRadius: CGFloat = 30) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}

/// Applies the app's own high-contrast switch to the whole window. All colours,
/// including those of iOS, then use their stronger variants.
struct ContrastOverride: UIViewRepresentable {
    let isHigh: Bool

    func makeUIView(context: Context) -> ContrastView { ContrastView() }

    func updateUIView(_ view: ContrastView, context: Context) { view.isHigh = isHigh }

    final class ContrastView: UIView {
        var isHigh = false {
            didSet { apply() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window else { return }
            if isHigh {
                window.traitOverrides.accessibilityContrast = .high
            } else {
                window.traitOverrides.remove(UITraitAccessibilityContrast.self)
            }
        }
    }
}

// MARK: - Share sheet

/// A file that is ready for the share sheet.
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
