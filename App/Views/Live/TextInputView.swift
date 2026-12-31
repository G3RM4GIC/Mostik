import SwiftUI
import UIKit

/// For typing or pasting text instead of speaking.
struct TextInputView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool
    @State private var text = ""
    @State private var side = LanguageChoice.first

    private var language: Language { side == .second ? model.session.second : model.session.first }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Language", selection: $side) {
                    Text(verbatim: model.session.first.name).tag(LanguageChoice.first)
                    Text(verbatim: model.session.second.name).tag(LanguageChoice.second)
                }
                .pickerStyle(.segmented)

                TextEditor(text: $text)
                    .font(.title2)
                    .focused($isFocused)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Type or paste text")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }

                HStack {
                    PasteButton(payloadType: String.self) { strings in
                        guard let pasted = strings.first else { return }
                        Task { @MainActor in
                            text += pasted
                            detectLanguage()
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    Spacer()
                    Button {
                        model.session.submit(text, language: language)
                        dismiss()
                    } label: {
                        Text("Translate").font(.headline).padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(text.trimmed.isEmpty)
                }
            }
            .padding()
            .navigationTitle("Type text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear {
                if model.settings.prefs.spokenLanguage == .second { side = .second }
                isFocused = true
            }
            .onChange(of: text) { detectLanguage() }
        }
        .presentationDetents([.medium, .large])
    }

    /// Switches the language by itself when the text clearly belongs to the other one.
    private func detectLanguage() {
        guard text.count >= 6 else { return }
        let first = LanguageArbiter.plausibility(of: text, in: model.session.first)
        let second = LanguageArbiter.plausibility(of: text, in: model.session.second)
        if second > first + 0.4 { side = .second }
        if first > second + 0.4 { side = .first }
    }
}
