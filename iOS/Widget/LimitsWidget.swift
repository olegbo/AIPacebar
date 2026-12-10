import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    var date: Date
    var readings: Readings
    var providers: [UsageSource] = UsageSource.allCases
    var demo = false
}

@MainActor
struct LimitsTimeline: @preconcurrency TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        let now = Date()
        let reset = now.addingTimeInterval(86_400)
        return .init(date: now, readings: .init(items: [
            .init(provider: .claude, usedPercent: 78.57, resetAt: reset, observedAt: now),
            .init(provider: .codex, usedPercent: 48.57, resetAt: reset, observedAt: now),
        ]), demo: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) :
            .init(date: .now, readings: PhoneSync.cached, providers: PhoneSync.visibleProviders, demo: PhoneSync.isDemo))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            async let registration: Void = PhoneSync.registerIfNeeded()
            _ = try? await PhoneSync.latest()
            let readings = PhoneSync.cached
            let demo = PhoneSync.isDemo
            let providers = PhoneSync.visibleProviders
            let now = Date()
            let events = providers.compactMap { readings[$0] }.flatMap { [$0.staleAt, $0.resetAt] }
            let progressTicks = providers.isEmpty ? [] : (1...5).map { now.addingTimeInterval(Double($0) * 300) }
            let dates = Set(events + progressTicks)
                .filter { $0 > now }.sorted()
            let entries = ([now] + dates).map { Entry(date: $0, readings: readings, providers: providers, demo: demo) }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
            // Registration and offline revokes do not gate rendering the selected source.
            await registration
        }
    }
}

struct LimitsPushHandler: WidgetPushHandler {
    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        let token = widgets.isEmpty ? nil : pushInfo.token
        Task { @MainActor in
            PhoneSync.recordPushToken(token)
            await PhoneSync.registerIfNeeded()
        }
    }
}

struct LimitsWidgetView: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        VStack(spacing: 4) {
            if entry.providers.isEmpty {
                Label("No providers selected", systemImage: "chart.bar.xaxis")
                    .font(.caption2)
            }
            ForEach(entry.providers, id: \.self) { source in
                PhonePill(source: source, reading: entry.readings[source], date: entry.date,
                          display: entry.readings.display?.settings,
                          height: family == .systemSmall ? 38 : 29,
                          monochrome: renderingMode != .fullColor, demo: entry.demo, showDemoBadge: true)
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
        .description("Weekly limit usage for Claude and Codex from your chosen source.")
        .supportedFamilies([.accessoryRectangular, .systemSmall])
        .contentMarginsDisabled()
        .pushHandler(LimitsPushHandler.self)
    }
}
