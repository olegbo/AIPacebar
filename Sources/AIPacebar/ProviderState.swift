import AppKit
import os
import UsageCore

let log = Logger(subsystem: "dev.oleg.aipacebar", category: "app")

/// Logs a failure in a form that can be diagnosed from a user's log without exposing the user.
/// Free text (system descriptions, Codex server messages) can contain paths with the user's
/// name or an account email, so it stays private; only names, domains and codes are public.
func logFailure(_ context: String, _ error: Error) {
    switch error {
    case UsageClientError.codex(let message):
        log.error("\(context, privacy: .public): UsageClientError.codex \(message, privacy: .private)")
    case let error as UsageClientError:
        // The other cases carry no payload, so the case name is all there is.
        log.error("\(context, privacy: .public): UsageClientError.\(String(describing: error), privacy: .public)")
    default:
        let nsError = error as NSError
        let underlying = (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).map { " <- \($0.domain) \($0.code)" } ?? ""
        log.error("\(context, privacy: .public): \(String(reflecting: type(of: error)), privacy: .public) \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)\(underlying, privacy: .public) \(String(describing: error), privacy: .private)")
    }
}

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
    /// Tells the current fetch from one that was replaced and is still winding down.
    private var fetchID = 0

    var provider: ProviderID { client.provider }
    /// The last fetch succeeded.
    var hasFreshData: Bool { weekly != nil && lastError == nil }

    init(client: UsageProvider) {
        self.client = client
    }

    func cancel() {
        inFlight?.cancel()
    }

    /// Skips the call while a fetch is running so a slow response can't overwrite a newer one.
    /// - Parameter restart: for a refresh the user asked for. A running fetch is dropped and a
    ///   new one started, so the click isn't lost while a fetch waits on a slow shell lookup and
    ///   then fails with "choose Refresh".
    func refresh(restart: Bool = false) {
        if restart {
            inFlight?.cancel()
            inFlight = nil
        }
        guard inFlight == nil else { return }
        lastAttempt = Date()
        fetchID += 1
        let id = fetchID
        inFlight = Task {
            defer { if fetchID == id { inFlight = nil } }
            do {
                let window = try await client.fetchWeekly()
                // Replaced while it ran: the newer fetch reports instead.
                guard fetchID == id else { return }
                weekly = window
                lastError = nil
                lastFetch = Date()
                log.info("\(self.provider.rawValue, privacy: .public): \(window.utilization, privacy: .public)% used")
            } catch {
                // A cancelled fetch belongs to a state that is being replaced: not a failure.
                if error is CancellationError || Task.isCancelled || fetchID != id { return }
                lastError = (error as? UsageClientError)?.description(language: language)
                    ?? language.text("Could not load provider data.", "Не удалось загрузить данные провайдера.")
                logFailure("\(self.provider.rawValue) fetch failed", error)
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
        return .init(progress, badge: provider.badge, stale: staleSince != nil)
    }

    /// When the shown numbers were last updated, if that was too long ago to trust them.
    private var staleSince: Date? {
        guard let weekly, weekly.isStale(at: Date()) else { return nil }
        return weekly.updatedAt
    }

    func tooltip(schedule: WorkSchedule) -> String {
        let name = provider.displayName
        var lines = [name]
        if let progress = progress(schedule: schedule) {
            lines.append(Formatting.tooltip(progress, calendar: .current))
            if let staleSince { lines.append("⚠︎ " + Formatting.staleWarning(updatedAt: staleSince, calendar: .current)) }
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
        // Claude without a file date gets no line: the time of the app's own re-read would say
        // "just now" about a snapshot that may be days old.
        guard let updated = weekly?.updatedAt ?? (provider == .claude ? nil : lastFetch) else { return nil }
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
        if let staleSince { lines.append("⚠︎ " + Formatting.staleWarning(updatedAt: staleSince, calendar: .current)) }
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
