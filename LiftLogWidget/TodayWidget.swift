import SwiftUI
import WidgetKit

/// Home and Lock Screen: this week, the next workout and what's still recovering.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LiftaToday", provider: TodayProvider()) { TodayView(entry: $0) }
            .configurationDisplayName("Lifta")
            .description("Your week, your next workout and which muscles are ready.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct TodayEntry: TimelineEntry {
    let date: Date
    /// nil until the app has run once, or when this install can't share data with the widget.
    let data: WidgetData?
}

struct TodayProvider: TimelineProvider {
    private static let sample = WidgetData(next: "Pull A", streak: 4, days: [.now], target: 4, recovering: [.init(name: "Chest", readyAt: Date.now.addingTimeInterval(32_400.0))])

    func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: .now, data: Self.sample) }
    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(TodayEntry(date: .now, data: WidgetData.load() ?? (context.isPreview ? Self.sample : nil)))
    }

    /// Redraws when a muscle becomes ready and at midnight; the app reloads it whenever something changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let data = WidgetData.load(), now = Date.now
        let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        let ready: [Date] = data?.stillRecovering(at: now).map(\.readyAt) ?? []
        let times: [Date] = [now] + ready.filter { $0 < midnight } + [midnight]
        completion(Timeline(entries: times.map { TodayEntry(date: $0, data: data) }, policy: .atEnd))
    }
}

struct TodayView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family
    private static let train = URL(string: "spotter://train")!
    private static let log = URL(string: "spotter://log")!

    var body: some View {
        Group {
            if let d = entry.data { filled(d) } else { empty }
        }
        .containerBackground(for: .widget) { Color(red: 0.11, green: 0.08, blue: 0.07) }
        .widgetURL(Self.train)
    }

    private var accent: Color { Color(red: 1, green: 0.42, blue: 0.29) }

    @ViewBuilder private var empty: some View {
        switch family {
        case .accessoryCircular: Image(systemName: "dumbbell.fill").font(.title2)
        case .accessoryInline: Text("Open Lifta")
        default:
            VStack(alignment: .leading, spacing: 4) {
                Label("Lifta", systemImage: "dumbbell.fill").font(.headline)
                Text("Tap to start a workout").font(.caption).foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
        }
    }

    private func title(_ d: WidgetData) -> String { d.active ?? d.next ?? "Pick a workout" }
    private func subtitle(_ d: WidgetData) -> String {
        if d.active != nil { return "\(d.done)/\(d.total) sets done" }
        guard let m = d.stillRecovering(at: entry.date).last else { return "Everything's recovered" }
        return "\(m.name) ready \(m.readyAt.formatted(.dateTime.weekday(.abbreviated).hour()))"
    }

    @ViewBuilder private func filled(_ d: WidgetData) -> some View {
        let week = d.daysThisWeek(at: entry.date)
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(min(week, d.target)), in: 0...Double(max(1, d.target))) { Image(systemName: "dumbbell.fill") } currentValueLabel: { Text("\(week)/\(d.target)") }
                .gaugeStyle(.accessoryCircular)
        case .accessoryInline:
            Text(d.active == nil ? "Next: \(title(d))" : "\(title(d)) \(d.done)/\(d.total)")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(title(d)).font(.headline).lineLimit(1)
                Text(subtitle(d)).font(.caption).lineLimit(1)
                Text("\(week)/\(d.target) this week").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            HStack(spacing: 14) {
                main(d, week)
                VStack(alignment: .leading, spacing: 5) {
                    let tired = d.stillRecovering(at: entry.date)
                    Text(tired.isEmpty ? "ALL RECOVERED" : "RECOVERING").font(.caption2.bold()).foregroundStyle(.secondary)
                    ForEach(tired.prefix(3), id: \.name) { m in
                        HStack {
                            Text(m.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(m.readyAt.formatted(.dateTime.weekday(.abbreviated).hour())).foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                    Spacer(minLength: 0)
                    Link(destination: Self.log) {
                        Label("Log fast", systemImage: "bolt.fill").font(.caption.bold()).foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 30).background(accent, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
        default:
            main(d, week).foregroundStyle(.white)
        }
    }

    private func main(_ d: WidgetData, _ week: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(week)/\(d.target)").font(.title2.bold().monospacedDigit())
                Spacer(minLength: 0)
                if d.streak > 0 { Text("\(d.streak) wk").font(.caption.bold()).foregroundStyle(accent) }
            }
            ProgressView(value: Double(min(week, d.target)), total: Double(max(1, d.target))).tint(accent)
            Spacer(minLength: 0)
            Text(d.active == nil ? "NEXT" : "IN PROGRESS").font(.caption2.bold()).foregroundStyle(accent)
            Text(title(d)).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
            Text(subtitle(d)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
