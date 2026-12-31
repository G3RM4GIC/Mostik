import SwiftUI
import WidgetKit

/// The complication: shows the language pair and whether the iPhone is listening.
@main
struct StatusComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Status", provider: StatusProvider()) { entry in
            StatusComplicationView(snapshot: entry.snapshot)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Status")
        .description("Shows whether your iPhone is translating.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct StatusEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedSnapshot
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: .now, snapshot: SharedSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(StatusEntry(date: .now, snapshot: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        completion(Timeline(entries: [StatusEntry(date: .now, snapshot: .load())], policy: .never))
    }
}

struct StatusComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: SharedSnapshot

    private var badge: String {
        "\(snapshot.firstLanguage.prefix(2).uppercased()) ⇄ \(snapshot.secondLanguage.prefix(2).uppercased())"
    }

    private var symbol: String { snapshot.isListening ? "waveform" : "pause.circle" }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(badge, systemImage: symbol)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label(badge, systemImage: symbol).font(.headline)
                Text(snapshot.lastTranslation ?? "").lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner:
            Image(systemName: symbol).font(.title2).widgetLabel(badge)
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol).font(.title3)
            }
        }
    }
}
