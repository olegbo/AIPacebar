import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    var date: Date
    var sources: [WidgetSourceSnapshot]
    var providers: [UsageSource] = UsageSource.allCases
    var demo = false
}

@MainActor
struct LimitsTimeline: @preconcurrency TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        let now = Date()
        let reset = now.addingTimeInterval(86_400)
        return .init(date: now, sources: [.init(id: nil, name: "", number: 1, readings: .init(items: [
            .init(provider: .claude, usedPercent: 78.57, resetAt: reset, observedAt: now),
            .init(provider: .codex, usedPercent: 48.57, resetAt: reset, observedAt: now),
        ]))], demo: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) :
            .init(date: .now, sources: PhoneSync.widgetSnapshots, providers: PhoneSync.visibleProviders, demo: PhoneSync.isDemo))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            async let registration: Void = PhoneSync.registerIfNeeded()
            await PhoneSync.refreshWidgetSources()
            let sources = PhoneSync.widgetSnapshots
            let demo = PhoneSync.isDemo
            let providers = PhoneSync.visibleProviders
            let now = Date()
            let events = sources.flatMap { snapshot in
                providers.compactMap { snapshot.readings[$0] }.flatMap { [$0.staleAt, $0.resetAt] }
            }
            let progressTicks = providers.isEmpty || sources.isEmpty ? [] : (1...5).map { now.addingTimeInterval(Double($0) * 300) }
            let dates = Set(events + progressTicks)
                .filter { $0 > now }.sorted()
            let entries = ([now] + dates).map { Entry(date: $0, sources: sources, providers: providers, demo: demo) }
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

    private var usesCompactLayout: Bool { family == .accessoryRectangular && entry.sources.count > 1 }

    var body: some View {
        VStack(spacing: usesCompactLayout ? 2 : 4) {
            if entry.providers.isEmpty {
                Label("No providers selected", systemImage: "chart.bar.xaxis")
                    .font(.caption2)
            } else if entry.sources.isEmpty {
                Label("Choose sources in AIPacebar", systemImage: "checklist")
                    .font(.caption2)
            } else {
                ForEach(entry.sources) { source in
                    pillGroup(source)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, family == .accessoryRectangular ? 1 : 11)
        .containerBackground(for: .widget) {
            if family == .accessoryRectangular {
                Color.clear
            } else {
                LinearGradient(colors: [Color(red: 0.22, green: 0.23, blue: 0.36),
                                        Color(red: 0.08, green: 0.09, blue: 0.17)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    private func pillGroup(_ source: WidgetSourceSnapshot) -> some View {
        let multipleSources = entry.sources.count > 1
        let compact = usesCompactLayout
        let layout = family == .systemMedium || compact
            ? AnyLayout(HStackLayout(spacing: compact ? 4 : 8))
            : AnyLayout(VStackLayout(spacing: multipleSources ? 2 : 4))
        let height: CGFloat
        switch family {
        case .systemSmall: height = multipleSources ? 24 : 38
        case .systemMedium: height = multipleSources ? 34 : 38
        default: height = compact ? 16 : 29
        }

        return VStack(alignment: .leading, spacing: compact ? 1 : 2) {
            if multipleSources {
                sourceTitle(source)
                    .font(.system(size: compact ? 10 : 12, weight: .bold))
                    .foregroundStyle(family == .accessoryRectangular ? Color.primary : Color.white)
                    .lineLimit(1)
            }
            layout {
                ForEach(entry.providers, id: \.self) { provider in
                    PhonePill(source: provider, reading: source.readings[provider], date: entry.date,
                              display: source.readings.display?.settings, height: height,
                              monochrome: renderingMode != .fullColor, demo: entry.demo, showDemoBadge: true)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func sourceTitle(_ source: WidgetSourceSnapshot) -> Text {
        source.name.isEmpty ? Text("Source \(source.number)") : Text(verbatim: source.name)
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
        .description("Weekly limit usage for Claude and Codex from up to two sources.")
        .supportedFamilies([.accessoryRectangular, .systemSmall, .systemMedium])
        .contentMarginsDisabled()
        .pushHandler(LimitsPushHandler.self)
    }
}
