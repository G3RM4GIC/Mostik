import PhotosUI
import SwiftUI
import VisionKit

/// Translates signs, menus and letters: live, from a photo, or written by hand.
struct CameraView: View {
    enum Mode: Hashable {
        case live, photo, handwriting
    }

    @Environment(AppModel.self) private var model
    @State private var mode = Mode.live
    @State private var translator = CameraTranslator(translation: AppModel.shared.translation)

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                LanguageBar()
                Picker("Source", selection: $mode) {
                    Text("Live").tag(Mode.live)
                    Text("Photo").tag(Mode.photo)
                    Text("Write").tag(Mode.handwriting)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)

                switch mode {
                case .live: LiveCameraView(translator: translator)
                case .photo: PhotoView(translator: translator)
                case .handwriting: HandwritingView(translator: translator)
                }
            }
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { StatusChip() }
            }
            .onChange(of: mode) { translator.clear() }
            .onChange(of: model.settings.prefs.firstLanguage + model.settings.prefs.secondLanguage) {
                translator.translateAgain(from: model.session.second, to: model.session.first)
            }
        }
    }
}

/// The camera reads foreign text, so it translates from the second into the first language.
private struct DirectionHint: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Text("Reads \(model.session.second.name), shows \(model.session.first.name). Swap the languages to turn this around.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
            .padding(.bottom, 8)
    }
}

// MARK: - Live

private struct LiveCameraView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let translator: CameraTranslator
    @State private var access = Permissions.camera
    @State private var isPaused = false

    var body: some View {
        Group {
            if !DataScannerViewController.isSupported {
                ContentUnavailableView(
                    "Live camera is not supported", systemImage: "camera",
                    description: Text("This device cannot translate live. Take a photo instead.")
                )
            } else if access == .granted {
                scanner
            } else {
                CameraPermissionView { access = Permissions.camera }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scanner: some View {
        VStack(spacing: 8) {
            LiveTextScanner(
                source: model.session.second, target: model.session.first,
                isActive: !isPaused && scenePhase == .active && model.selectedTab == .camera && model.stage == nil,
                translator: translator
            )
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(alignment: .top) {
                if let problem = translator.problem { ProblemLabel(message: problem).padding(12) }
            }
            .overlay(alignment: .bottom) {
                Button(isPaused ? "Continue" : "Freeze", systemImage: isPaused ? "play.fill" : "pause.fill") { isPaused.toggle() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(16)
            }
            .padding(.horizontal, 12)
            DirectionHint()
        }
    }
}

private struct CameraPermissionView: View {
    let onChange: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Camera access needed", systemImage: "camera")
        } description: {
            Text("The camera only reads text. Pictures are not saved and do not leave this device.")
        } actions: {
            if Permissions.camera == .notAsked {
                Button("Allow camera") {
                    Task {
                        _ = await Permissions.requestCamera()
                        onChange()
                    }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Open iOS Settings") { SystemSettings.open() }.buttonStyle(.borderedProminent)
            }
        }
    }
}

struct ProblemLabel: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        Button { model.showsLanguagePacks = true } label: {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .multilineTextAlignment(.leading)
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Shows the language packs."))
    }
}

// MARK: - Photo

private struct PhotoView: View {
    @Environment(AppModel.self) private var model
    let translator: CameraTranslator
    @State private var pickedItem: PhotosPickerItem?
    @State private var showsCamera = false

    var body: some View {
        VStack(spacing: 12) {
            if let image = translator.image {
                PictureResult(image: image, translator: translator)
            } else {
                ContentUnavailableView(
                    "Translate a photo", systemImage: "text.viewfinder",
                    description: Text("Good for menus, letters and forms. The photo stays on this device.")
                )
            }
            HStack(spacing: 12) {
                PhotosPicker(selection: $pickedItem, matching: .images) {
                    Label("Choose photo", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { Task { await openCamera() } } label: {
                    Label("Take photo", systemImage: "camera").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            }
            .controlSize(.large)
            .padding(.horizontal, 12)
            DirectionHint()
        }
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
        .fullScreenCover(isPresented: $showsCamera) {
            PhotoCamera { image in read(image) }.ignoresSafeArea()
        }
    }

    private func openCamera() async {
        if await Permissions.requestCamera() {
            showsCamera = true
        } else {
            translator.problem = String(localized: "The camera is switched off for this app. Allow it in the iOS settings.")
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
            read(image)
        } else {
            translator.problem = String(localized: "This picture could not be opened.")
        }
        pickedItem = nil
    }

    private func read(_ image: UIImage) {
        translator.read(image, from: model.session.second, to: model.session.first)
    }
}

/// The picture with translations on top, and the same texts as a list below.
struct PictureResult: View {
    @Environment(AppModel.self) private var model
    let image: UIImage
    let translator: CameraTranslator
    @State private var showsOverlay = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay { if showsOverlay { translatedLabels } }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .accessibilityLabel(Text("Your picture"))
                HStack {
                    Toggle("Show translation in the picture", isOn: $showsOverlay).font(.subheadline)
                }
                if translator.isWorking { ProgressView().frame(maxWidth: .infinity) }
                if let problem = translator.problem { ProblemLabel(message: problem) }
                ForEach(translator.blocks) { block in
                    BlockRow(block: block, source: model.session.second, target: model.session.first)
                    Divider()
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private var translatedLabels: some View {
        GeometryReader { proxy in
            ForEach(translator.blocks) { block in
                if let translation = block.translation {
                    let width = block.box.width * proxy.size.width
                    let height = block.box.height * proxy.size.height
                    Text(verbatim: translation)
                        .font(.system(size: 40, weight: .semibold))
                        .minimumScaleFactor(0.1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .frame(width: max(width, 24), height: max(height, 14))
                        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 4))
                        .position(
                            x: block.box.midX * proxy.size.width,
                            y: block.box.midY * proxy.size.height
                        )
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct BlockRow: View {
    @Environment(AppModel.self) private var model
    let block: RecognizedBlock
    let source: Language
    let target: Language

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: block.text)
                .font(.subheadline)
                .foregroundStyle(Theme.original)
                .textDirection(of: source)
                .textSelection(.enabled)
            if let translation = block.translation {
                Text(verbatim: translation)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.translation)
                    .textDirection(of: target)
                    .textSelection(.enabled)
                HStack {
                    SpeakButton(text: translation, language: target)
                    Spacer()
                    Button("Save", systemImage: "text.badge.plus") {
                        model.session.submit(block.text, language: source, translation: translation)
                    }
                    .accessibilityHint(Text("Adds the text to the current conversation."))
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
        }
    }
}

/// The camera of iOS for taking one photo.
private struct PhotoCamera: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onPhoto: (UIImage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: PhotoCamera

        init(_ parent: PhotoCamera) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage { parent.onPhoto(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
