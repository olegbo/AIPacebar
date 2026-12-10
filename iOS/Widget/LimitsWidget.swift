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

    var body: some View {
        VStack(spacing: 4) {
            if entry.providers.isEmpty {
                Label("No providers selected", systemImage: "chart.bar.xaxis")
                    .font(.caption2)
            } else if entry.sources.isEmpty {
                Label("Choose sources in AIPacebar", systemImage: "checklist")
                    .font(.caption2)
            } else if entry.sources.count == 1, let source = entry.sources.first {
                ForEach(entry.providers, id: \.self) { provider in
                    PhonePill(source: provider, reading: source.readings[provider], date: entry.date,
                              display: source.readings.display?.settings,
                              height: family == .systemSmall ? 38 : 29,
                              monochrome: renderingMode != .fullColor, demo: entry.demo, showDemoBadge: true)
                }
            } else {
                ForEach(entry.sources) { source in
                    VStack(alignment: .leading, spacing: 1) {
                        sourceTitle(source)
                            .font(.system(size: family == .systemSmall ? 12 : 10, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        HStack(spacing: 4) {
                            ForEach(entry.providers, id: \.self) { provider in
                                compactLimit(source, provider)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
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

    private func sourceTitle(_ source: WidgetSourceSnapshot) -> Text {
        source.name.isEmpty ? Text("Source \(source.number)") : Text(verbatim: source.name)
    }

    private func compactLimit(_ source: WidgetSourceSnapshot, _ provider: UsageSource) -> some View {
        let reading = source.readings[provider]
        let pace = reading.flatMap { value in
            if let display = source.readings.display?.settings {
                return display.pace(usedPercent: value.usedPercent, resetAt: value.resetAt, date: entry.date)
            }
            return PacePill(usedPercent: value.usedPercent, resetsAt: value.resetAt, now: entry.date)
        }
        let stale = pace != nil && (reading.map { $0.staleAt <= entry.date } ?? false)
        return HStack(spacing: 2) {
            Text(verbatim: provider == .claude ? "CL" : "CX")
                .fontWeight(.bold)
            if stale { Image(systemName: "clock").imageScale(.small) }
            Text(verbatim: pace?.label ?? "–")
                .monospacedDigit()
        }
        .font(.system(size: family == .systemSmall ? 11 : 9, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: family == .systemSmall ? 22 : 16)
        .background(.primary.opacity(stale ? 0.10 : 0.18), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(provider.title))
        .accessibilityValue(compactValue(pace, stale: stale, reading: reading))
    }

    private func compactValue(_ pace: PacePill?, stale: Bool, reading: Reading?) -> Text {
        guard let pace else { return reading == nil ? Text("No reading yet") : Text("Waiting for a new window") }
        return stale ? Text("\(pace.label). Reading is out of date.") : Text(verbatim: pace.label)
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
        .supportedFamilies([.accessoryRectangular, .systemSmall])
        .contentMarginsDisabled()
        .pushHandler(LimitsPushHandler.self)
    }
}
