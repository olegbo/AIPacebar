import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    var date: Date
    var readings: Readings
    var demo = false
}

struct LimitsTimeline: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        let now = Date()
        let reset = now.addingTimeInterval(86_400)
        return .init(date: now, readings: .init(items: [
            .init(provider: .claude, usedPercent: 78.57, resetAt: reset, observedAt: now),
            .init(provider: .codex, usedPercent: 48.57, resetAt: reset, observedAt: now),
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : .init(date: .now, readings: PhoneSync.cached, demo: PhoneSync.isDemo))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            async let registration: Void = PhoneSync.registerIfNeeded()
            let readings: Readings
            do { readings = try await PhoneSync.latest() }
            catch { readings = PhoneSync.cached }
            let demo = PhoneSync.isDemo
            let now = Date()
            let dates = Set(readings.items.flatMap { [$0.staleAt, $0.resetAt] })
                .filter { $0 > now }.sorted()
            let entries = ([now] + dates).map { Entry(date: $0, readings: readings, demo: demo) }
            await registration
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
        }
    }
}

struct LimitsPushHandler: WidgetPushHandler {
    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        PhoneSync.recordPushToken(widgets.isEmpty ? nil : pushInfo.token)
        Task { await PhoneSync.registerIfNeeded() }
    }
}

struct LimitsWidgetView: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        VStack(spacing: 4) {
            ForEach(UsageSource.allCases, id: \.self) { source in
                PhonePill(source: source, reading: entry.readings[source], date: entry.date,
                          height: family == .systemSmall ? 38 : 29,
                          monochrome: renderingMode != .fullColor, demo: entry.demo)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, family == .systemSmall ? 11 : 1)
        .containerBackground(for: .widget) {
            if family == .systemSmall {
                LinearGradient(colors: [Color(red: 0.22, green: 0.23, blue: 0.36),
                                        Color(red: 0.08, green: 0.09, blue: 0.17)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                Color.clear
            }
        }
    }
}

@main
struct LimitsWidget: Widget {
    var body: some WidgetConfiguration {
        // Keep the existing widget kind so the previous beta's pinned widget upgrades in place.
        StaticConfiguration(kind: "CodexRemaining", provider: LimitsTimeline()) { entry in
            LimitsWidgetView(entry: entry)
        }
        .configurationDisplayName("Claude and Codex usage")
        .description("Weekly limit usage for Claude and Codex from AIPacebar on your Mac.")
        .supportedFamilies([.accessoryRectangular, .systemSmall])
        .contentMarginsDisabled()
        .pushHandler(LimitsPushHandler.self)
    }
}
