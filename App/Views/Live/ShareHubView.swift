import SwiftUI
import UIKit

/// Everything about sharing in one place: text, picture, browser and second device.
struct ShareHubView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sharedFile: SharedFile?
    @State private var problem: String?

    private var session: LiveSession { model.session }

    var body: some View {
        NavigationStack {
            List {
                translationSection
                BrowserSection()
                DevicesSection()
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $sharedFile) { file in ActivityView(items: [file.url]) }
            .alert("Export failed", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: problem ?? "")
            }
        }
    }

    @ViewBuilder
    private var translationSection: some View {
        Section("Translation") {
            if let last = session.utterances.last {
                ShareLink(item: "\(last.originalText)\n\n\(last.translatedText)") {
                    Label("Last sentence as text", systemImage: "text.quote")
                }
                Button("Last sentence as picture", systemImage: "photo") { sharePicture(of: last) }
                    .disabled(last.translatedText.isEmpty)
            }
            if let conversation = session.conversation, !session.utterances.isEmpty {
                Menu("Whole conversation", systemImage: "doc.text") {
                    ForEach(TranscriptExporter.Format.allCases) { format in
                        Button { export(conversation, format) } label: { Label(format.title, systemImage: format.symbol) }
                    }
                }
            } else {
                Text("Nothing to share yet.").foregroundStyle(.secondary)
            }
        }
    }

    private func sharePicture(of utterance: Utterance) {
        let card = ShareCard(
            original: utterance.originalText, translation: utterance.translatedText,
            source: model.languages.language(utterance.sourceLanguage),
            target: model.languages.language(utterance.targetLanguage)
        )
        if let url = card.pngFile() { sharedFile = SharedFile(url: url) }
    }

    private func export(_ conversation: Conversation, _ format: TranscriptExporter.Format) {
        do {
            let url = try TranscriptExporter.file(for: conversation, format: format, languages: model.languages)
            sharedFile = SharedFile(url: url)
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Lets others follow in their browser after scanning a QR code.
private struct BrowserSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            switch model.browserShare.state {
            case .stopped:
                Button("Start for browsers nearby", systemImage: "qrcode") { model.browserShare.start(with: model.session) }
            case .starting:
                HStack {
                    ProgressView()
                    Text("Starting…")
                }
            case .running(let url):
                VStack(spacing: 14) {
                    if let code = QRCode.image(for: url.absoluteString) {
                        Image(uiImage: code)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 240)
                            .padding(12)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityLabel(Text("QR code for the live page"))
                    }
                    Text(verbatim: url.absoluteString)
                        .font(.footnote.monospaced())
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                    Text("Viewers: \(model.browserShare.viewerCount)").font(.subheadline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                Button("Stop", systemImage: "stop.circle", role: .destructive) { model.browserShare.stop() }
            case .failed(let message):
                Label(message, systemImage: "wifi.exclamationmark")
                Button("Try again") { model.browserShare.start(with: model.session) }
            }
        } header: {
            Text("Follow in a browser")
        } footer: {
            Text("Others scan the code and read along without installing anything. They must be in the same Wi-Fi or use your hotspot. The page is not encrypted, so only use networks you trust. It works while this app is open.")
        }
    }
}

/// Connects a second iPhone or iPad with this app.
private struct DevicesSection: View {
    @Environment(AppModel.self) private var model
    @AppStorage(PeerSession.nameKey) private var name = ""

    private var peers: PeerSession { model.peers }

    var body: some View {
        Section {
            switch peers.status {
            case .off:
                TextField("Your name", text: $name)
                    .textContentType(.givenName)
                    .submitLabel(.done)
                Button("Find devices nearby", systemImage: "iphone.radiowaves.left.and.right") {
                    peers.start(name: name.trimmed.isEmpty ? UIDevice.current.name : name.trimmed)
                }
            case .searching:
                HStack {
                    ProgressView()
                    Text("Looking for devices with this screen open…")
                }
                ForEach(peers.nearby) { device in
                    Button { peers.invite(device) } label: { Label(device.name, systemImage: "iphone") }
                }
                stopButton
            case .connecting(let name):
                HStack {
                    ProgressView()
                    Text("Waiting for \(name)…")
                }
                stopButton
            case .connected(let names):
                Label("Connected with \(names.formatted())", systemImage: "checkmark.circle.fill")
                stopButton
            }
        } header: {
            Text("Second device")
        } footer: {
            Text("Both people use this app on their own device. Works without internet through Wi-Fi and Bluetooth, encrypted.")
        }
    }

    private var stopButton: some View {
        Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { peers.stop() }
    }
}
