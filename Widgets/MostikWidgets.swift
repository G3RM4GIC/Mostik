import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct MostikWidgets: WidgetBundle {
    var body: some Widget {
        QuickStartWidget()
        ListeningLiveActivity()
        ListenControl()
    }
}

// MARK: - Home Screen and Lock Screen

struct QuickStartEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedSnapshot

    var firstName: String { Self.name(of: snapshot.firstLanguage) }
    var secondName: String { Self.name(of: snapshot.secondLanguage) }
    var badge: String { "\(snapshot.firstLanguage.prefix(2).uppercased()) ⇄ \(snapshot.secondLanguage.prefix(2).uppercased())" }

    private static func name(of code: String) -> String {
        let name = Locale.current.localizedString(forIdentifier: code) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

struct QuickStartProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickStartEntry {
        QuickStartEntry(date: .now, snapshot: SharedSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickStartEntry) -> Void) {
        completion(QuickStartEntry(date: .now, snapshot: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickStartEntry>) -> Void) {
        // The app asks for a reload whenever something changes, so no schedule is needed.
        completion(Timeline(entries: [QuickStartEntry(date: .now, snapshot: .load())], policy: .never))
    }
}

struct QuickStartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuickStart", provider: QuickStartProvider()) { entry in
            QuickStartView(entry: entry)
                .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
        }
        .configurationDisplayName("Quick start")
        .description("Starts the live translation with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct QuickStartView: View {
    @Environment(\.widgetFamily) private var family
    let entry: QuickStartEntry

    var body: some View {
        switch family {
        case .systemMedium: medium
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: Label(entry.badge, systemImage: "waveform").widgetURL(PendingAction.listen.url)
        default: small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            microphone(size: 44)
            Spacer(minLength: 0)
            languages
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(PendingAction.listen.url)
    }

    private var medium: some View {
        HStack(spacing: 16) {
            Link(destination: PendingAction.listen.url) {
                VStack(alignment: .leading, spacing: 6) {
                    microphone(size: 44)
                    Spacer(minLength: 0)
                    languages
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if let translation = entry.snapshot.lastTranslation, !translation.isEmpty {
                Link(destination: PendingAction.show.url) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.snapshot.lastOriginal ?? "").font(.caption).foregroundStyle(Theme.original).lineLimit(2)
                        Text(translation).font(.headline).foregroundStyle(Theme.translation).lineLimit(4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    shortcut("Type", symbol: "keyboard", action: .type)
                    shortcut("Camera", symbol: "camera.viewfinder", action: .camera)
                    shortcut("Phrases", symbol: "text.bubble", action: .phrases)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: entry.snapshot.isListening ? "waveform" : "mic.fill").font(.title2)
        }
        .widgetURL(PendingAction.listen.url)
        .accessibilityLabel(Text("Start listening"))
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(entry.badge, systemImage: "waveform").font(.headline)
            Text(entry.snapshot.lastTranslation ?? String(localized: "Tap to translate")).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(PendingAction.listen.url)
    }

    private var languages: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entry.firstName).foregroundStyle(Theme.original)
            Text(entry.secondName).foregroundStyle(Theme.translation)
        }
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func microphone(size: CGFloat) -> some View {
        Image(systemName: entry.snapshot.isListening ? "waveform" : "mic.fill")
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(entry.snapshot.isListening ? Color.red : Theme.original, in: Circle())
            .accessibilityLabel(Text(entry.snapshot.isListening ? "Listening" : "Start listening"))
    }

    private func shortcut(_ title: LocalizedStringKey, symbol: String, action: PendingAction) -> some View {
        Link(destination: action.url) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Live Activity

struct ListeningLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningAttributes.self) { context in
            ListeningActivityView(context: context)
                .activityBackgroundTint(Color(uiColor: .systemBackground))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(Self.badge(context.attributes), systemImage: "waveform").font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: Self.duration(context.attributes), countsDown: false)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(Self.latest(context.state)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        StopButton()
                    }
                }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(.orange)
            } compactTrailing: {
                Text(context.attributes.secondLanguage.prefix(2).uppercased()).font(.caption.bold())
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(.orange)
            }
            .widgetURL(URL(string: "mostik://show"))
        }
        // The small size appears in the Smart Stack of the Apple Watch.
        .supplementalActivityFamilies([.small])
    }

    static func badge(_ attributes: ListeningAttributes) -> String {
        "\(attributes.firstLanguage.prefix(2).uppercased()) ⇄ \(attributes.secondLanguage.prefix(2).uppercased())"
    }

    /// iOS ends a Live Activity after eight hours.
    static func duration(_ attributes: ListeningAttributes) -> ClosedRange<Date> {
        attributes.startedAt...attributes.startedAt.addingTimeInterval(8 * 3600)
    }

    static func latest(_ state: ListeningAttributes.ContentState) -> String {
        state.latest.isEmpty ? String(localized: "Listening…") : state.latest
    }
}

private struct ListeningActivityView: View {
    @Environment(\.activityFamily) private var family
    let context: ActivityViewContext<ListeningAttributes>

    var body: some View {
        if family == .small {
            VStack(alignment: .leading, spacing: 2) {
                Label(ListeningLiveActivity.badge(context.attributes), systemImage: "waveform").font(.headline)
                Text(ListeningLiveActivity.latest(context.state)).font(.caption).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        } else {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label(ListeningLiveActivity.badge(context.attributes), systemImage: "waveform").font(.headline)
                        Text(timerInterval: ListeningLiveActivity.duration(context.attributes), countsDown: false)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Text(ListeningLiveActivity.latest(context.state)).font(.subheadline).lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StopButton()
            }
            .padding(16)
        }
    }
}

private struct StopButton: View {
    var body: some View {
        Button(intent: StopListeningIntent()) {
            Image(systemName: "stop.fill").font(.title3).frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(Color.red, in: Circle())
        .accessibilityLabel(Text("Stop listening"))
    }
}

// MARK: - Control Center, Lock Screen button and Action button

struct ListenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ListenControl") {
            ControlWidgetButton(action: StartListeningIntent()) {
                Label("Live Translation", systemImage: "waveform")
            }
        }
        .displayName("Live Translation")
        .description("Opens the app and starts listening.")
    }
}
