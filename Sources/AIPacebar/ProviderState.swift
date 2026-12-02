import AppKit
import os
import UsageCore

let log = Logger(subsystem: "dev.oleg.aipacebar", category: "app")

/// One provider's weekly limit: fetching, error state and the texts shown for it.
@MainActor
final class ProviderState {
    let client: UsageProvider
    private let language = AppLanguage.current
    /// Called after every fetch so the pills showing this provider can redraw.
    var onChange: (() -> Void)?

    private var weekly: LimitWindow?
    private var lastError: String?
    private var lastFetch: Date?
    private var lastAttempt: Date?
    private var inFlight: Task<Void, Never>?

    var provider: ProviderID { client.provider }

    init(client: UsageProvider) {
        self.client = client
    }

    func cancel() {
        inFlight?.cancel()
    }

    /// Skips the call while a fetch is running so a slow response can't overwrite a newer one.
    func refresh() {
        guard inFlight == nil else { return }
        lastAttempt = Date()
        inFlight = Task {
            defer { inFlight = nil }
            do {
                let window = try await client.fetchWeekly()
                weekly = window
                lastError = nil
                lastFetch = Date()
                log.info("\(self.provider.rawValue, privacy: .public): \(window.utilization, privacy: .public)% used")
            } catch {
                lastError = (error as? UsageClientError)?.description(language: language)
                    ?? language.text("Could not load provider data.", "Не удалось загрузить данные провайдера.")
                log.error("\(self.provider.rawValue, privacy: .public) fetch failed: \(String(describing: error), privacy: .public)")
            }
            onChange?()
        }
    }

    /// Fetches the new week right after a reset, but at most once per `minInterval`
    /// so a failing source isn't hammered.
    func refreshIfExpired(minInterval: TimeInterval) {
        guard let weekly, weekly.isExpired(at: Date()),
              Date().timeIntervalSince(lastAttempt ?? .distantPast) >= minInterval else { return }
        refresh()
    }

    func row(schedule: WorkSchedule) -> StatusImage.Row {
        guard let progress = progress(schedule: schedule) else {
            return .placeholder(lastError == nil ? "–/7" : "?/7", badge: provider.badge)
        }
        return .init(progress, badge: provider.badge)
    }

    func tooltip(schedule: WorkSchedule) -> String {
        let name = provider.displayName
        var lines = [name]
        if let progress = progress(schedule: schedule) {
            lines.append(Formatting.tooltip(progress, calendar: .current))
            if let lastError { lines.append("⚠︎ \(lastError)") }
        } else {
            lines.append(lastError ?? loading)
        }
        if let updated = updatedLine() { lines.append(updated) }
        return lines.joined(separator: "\n")
    }

    /// How old the numbers are. For Claude this is when the status line last wrote the snapshot,
    /// not when the app re-read it, so a stale export is visible.
    private func updatedLine() -> String? {
        guard let updated = weekly?.updatedAt ?? lastFetch else { return nil }
        return Formatting.updatedAgo(Date().timeIntervalSince(updated), language: language)
    }

    func accessibilityText(schedule: WorkSchedule) -> String {
        let name = provider.displayName
        let label = language.text("\(name) limit", "Лимит \(name)")
        guard let progress = progress(schedule: schedule) else { return "\(label): \(lastError ?? loading)" }
        let percent = Formatting.percent(progress.utilization)
        let days = Formatting.days(progress.usedDays)
        return "\(label): " + language.text("\(percent), \(days) of 7 days", "\(percent), \(days) из 7 дней")
    }

    /// Lines for the menu.
    func detailLines(schedule: WorkSchedule) -> [String] {
        var lines = progress(schedule: schedule)
            .map { Formatting.tooltip($0, calendar: .current).components(separatedBy: "\n") }
            ?? [lastError ?? loading]
        if let updated = updatedLine() { lines.append(updated) }
        return lines
    }

    private var loading: String { language.text("Loading…", "Загрузка…") }

    private func progress(schedule: WorkSchedule) -> WeekProgress? {
        guard let weekly else { return nil }
        let now = Date()
        if provider == .claude, weekly.isExpired(at: now) { return nil }
        let window = weekly.current(at: now)
        return WeekProgress(utilization: window.utilization / 100, resetsAt: window.resetsAt,
                            now: now, schedule: schedule, calendar: .current)
    }
}
