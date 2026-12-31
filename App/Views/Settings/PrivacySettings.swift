import SwiftUI

/// What is stored, for how long, and how to delete it.
struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @State private var asksForHistoryDeletion = false
    @State private var asksForReset = false

    private static let periods = [0, 7, 30, 90, 365]

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                Toggle("Save conversations", isOn: $settings.prefs.savesHistory)
                Picker("Delete automatically", selection: $settings.prefs.autoDeleteDays) {
                    ForEach(Self.periods, id: \.self) { days in
                        if days == 0 { Text("Never").tag(days) } else { Text("After \(days) days").tag(days) }
                    }
                }
                .disabled(!settings.prefs.savesHistory)
            } header: {
                Text("History")
            } footer: {
                Text("If saving is off, a conversation disappears when you start a new one or close the app.")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { model.settings.prefs.locksHistory },
                    set: { isOn in Task { await setLock(isOn) } }
                )) {
                    Text("Lock history with \(AppLock.method.name)")
                }
                .disabled(!AppLock.isAvailable)
                Toggle("Show last translation in widgets and on the Lock Screen", isOn: $settings.prefs.widgetShowsLastTranslation)
                Toggle("Include history in device backups", isOn: $settings.prefs.includesHistoryInBackup)
            } footer: {
                Text("Without backup your history exists only on this device and is lost if you change it.")
            }

            Section("What happens with your data") {
                fact("waveform", "Sound is never saved. It is only used to recognise the words.")
                fact("iphone", "Recognition and translation run on this device.")
                fact("cloud", "Texts only go to DeepL if you switched cloud translation on.")
                fact("chart.bar", "The app contains no advertising, no analytics and no tracking.")
            }

            Section {
                Button("Delete all conversations", role: .destructive) { asksForHistoryDeletion = true }
                Button("Delete all data and settings", role: .destructive) { asksForReset = true }
            }
        }
        .navigationTitle("History and privacy")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.prefs.savesHistory) {
            // The running conversation keeps its place; the next sentence follows the new choice.
            model.session.startNewConversation()
        }
        .onChange(of: settings.prefs.includesHistoryInBackup) { _, isIncluded in
            model.history.setIncludedInBackup(isIncluded)
        }
        .onChange(of: settings.prefs.widgetShowsLastTranslation) {
            model.status.settingsChanged(isListening: model.session.isActive)
        }
        .onChange(of: settings.prefs.autoDeleteDays) { _, days in
            model.history.deleteConversations(olderThan: days, except: model.session.conversation)
        }
        .confirmationDialog("Delete all conversations?", isPresented: $asksForHistoryDeletion, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { model.deleteAllConversations() }
        } message: {
            Text("This cannot be undone. Your phrases and your glossary stay.")
        }
        .confirmationDialog("Delete all data and settings?", isPresented: $asksForReset, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { model.deleteAllData() }
        } message: {
            Text("Conversations, phrases, glossary, corrections, keys and settings are deleted from this device. This cannot be undone. Language packs belong to iOS and stay installed.")
        }
    }

    private func fact(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: symbol)
        }
    }

    /// Changing the lock needs the same check as opening it.
    private func setLock(_ isOn: Bool) async {
        if await model.lock.unlock() { model.settings.prefs.locksHistory = isOn }
    }
}
