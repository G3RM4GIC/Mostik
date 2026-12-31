import Combine
import SwiftUI

/// The frame of the app: tabs on iPhone, a sidebar on iPad, and the full-screen views on top.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var bindable = model
        @Bindable var peers = model.peers

        ZStack {
            tabs
            // Shown on top instead of as a separate screen, so that `TranslationHost` stays visible.
            if let stage = model.stage {
                StageView(stage: stage)
                    .transition(.opacity)
                    .zIndex(1)
            }
            if !model.settings.prefs.hasCompletedOnboarding {
                OnboardingView()
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.stage)
        .animation(.easeInOut(duration: 0.25), value: model.settings.prefs.hasCompletedOnboarding)
        .background { TranslationHost(bridge: model.translation.apple.bridge) }
        .background { ContrastOverride(isHigh: model.settings.prefs.highContrast) }
        .preferredColorScheme(model.settings.prefs.appearance.colorScheme)
        .sheet(isPresented: $bindable.showsLanguagePacks) {
            NavigationStack {
                LanguagePacksView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.showsLanguagePacks = false }
                        }
                    }
            }
        }
        .sheet(item: $peers.invitation) { invitation in
            InvitationView(invitation: invitation)
        }
        .task { await model.appDidStart() }
        .onChange(of: scenePhase, initial: true) { _, phase in model.phaseChanged(to: phase) }
        .onOpenURL { url in
            if let action = PendingAction(url: url), model.settings.prefs.hasCompletedOnboarding { model.perform(action) }
        }
        .onReceive(NotificationCenter.default.publisher(for: PendingAction.didChange).receive(on: DispatchQueue.main)) { _ in
            model.handlePendingAction()
        }
    }

    private var tabs: some View {
        @Bindable var bindable = model

        return TabView(selection: $bindable.selectedTab) {
            Tab("Live", systemImage: "waveform", value: AppTab.live) {
                LiveView()
            }
            Tab("Camera", systemImage: "camera.viewfinder", value: AppTab.camera) {
                CameraView()
            }
            Tab("Phrases", systemImage: "text.bubble", value: AppTab.phrases) {
                PhrasesView()
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                HistoryView()
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // The tabs must not be reachable for VoiceOver behind a full-screen view.
        .accessibilityHidden(model.stage != nil || !model.settings.prefs.hasCompletedOnboarding)
    }
}

/// Asks before another device may join the session.
struct InvitationView: View {
    let invitation: PeerSession.Invitation

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("\(invitation.name) wants to connect")
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            Text("Both devices then show every finished sentence of the other one.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button {
                invitation.answer(true)
            } label: {
                Text("Connect").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button("Decline", role: .cancel) { invitation.answer(false) }
        }
        .padding(28)
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }
}
