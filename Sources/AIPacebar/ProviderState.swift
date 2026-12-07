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

/// One provider's limit: fetching, error state and the texts shown for it.
@MainActor
final class ProviderState {
    let client: UsageProvider
    private let language = AppLanguage.current
    /// Called after every fetch so the pills showing this provider can redraw.
    var onChange: (() -> Void)?

    private var window: LimitWindow?
    private var lastError: String?
    /// Why the live source failed while fallback numbers are shown: a note, not an error.
    private var fallbackNote: String?
    private var lastFetch: Date?
    private var lastAttempt: Date?
    private var inFlight: Task<Void, Never>?
    /// Tells the current fetch from one that was replaced and is still winding down.
    private var fetchID = 0

    var provider: ProviderID { client.provider }
    /// The last fetch succeeded.
    var hasFreshData: Bool { window != nil && lastError == nil }

    var phoneReading: PhoneSyncReading? {
        guard provider.supportsPhoneSync, hasFreshData, let window, !window.isExpired(at: Date()),
              let observedAt = window.updatedAt ?? (provider == .codex ? lastFetch : nil) else { return nil }
        return .init(provider: provider, usedPercent: window.utilization, resetAt: window.resetsAt, observedAt: observedAt)
    }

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
                let fetched = try await client.fetchLimit()
                // Replaced while it ran: the newer fetch reports instead.
                guard fetchID == id else { return }
                window = fetched
                lastError = nil
                fallbackNote = nil
                lastFetch = Date()
                log.info("\(self.provider.rawValue, privacy: .public): \(fetched.utilization, privacy: .public)% used")
            } catch {
                // A cancelled fetch belongs to a state that is being replaced: not a failure.
                if error is CancellationError || Task.isCancelled || fetchID != id { return }
                let fallback = error as? FallbackWindow
                let cause = fallback?.cause ?? error
                let message = (cause as? UsageClientError)?.description(language: language)
                    ?? language.text("Could not load provider data.", "Не удалось загрузить данные провайдера.")
                if let fallback {
                    // Decision: numbers were delivered, so this is not shown as a failure. Their
                    // age speaks through the stale warning; the cause stays visible as a note so
                    // the user knows why the live limit is missing.
                    // One failed request must not swap newer numbers for an older snapshot.
                    if fallback.window.mayReplace(window, at: Date()) { window = fallback.window }
                    lastError = nil
                    fallbackNote = message
                    lastFetch = Date()
                } else {
                    lastError = message
                    fallbackNote = nil
                    if let error = cause as? UsageClientError {
                        switch error {
                        case .cursorSignInRequired, .cursorFolderUnavailable, .cursorLimitUnavailable:
                            window = nil
                            lastFetch = nil
                        default: break
                        }
                    }
                }
                logFailure("\(self.provider.rawValue) fetch failed", cause)
            }
            onChange?()
        }
    }

    /// Fetches the new window right after a reset, but at most once per `minInterval`
    /// so a failing source isn't hammered.
    func refreshIfExpired(minInterval: TimeInterval) {
        guard let window, window.isExpired(at: Date()),
              Date().timeIntervalSince(lastAttempt ?? .distantPast) >= minInterval else { return }
        refresh()
    }

    func row(schedule: WorkSchedule) -> StatusImage.Row {
        let pace = progress(schedule: schedule)?.workPacePill
        return .init(brand: provider.brand, pace: pace,
                     stale: pace != nil && (staleSince != nil || lastError != nil),
                     usesPercentages: provider.isCursor)
    }

    /// When the shown numbers were last updated, if that was too long ago to trust them.
    private var staleSince: Date? {
        guard let window, window.isStale(at: Date()) else { return nil }
        return window.updatedAt
    }

    private var staleWarning: String? {
        guard let staleSince else { return nil }
        if provider.isCursor { return language.text("⚠︎ Data is out of date.", "⚠︎ Данные устарели.") }
        return "⚠︎ " + Formatting.staleWarning(updatedAt: staleSince, calendar: .current)
    }

    func tooltip(schedule: WorkSchedule) -> String {
        let name = provider.displayName
        var lines = [name]
        if let progress = progress(schedule: schedule) {
            lines.append(Formatting.tooltip(progress, calendar: .current, billingCycle: provider.isCursor))
            if let warning = staleWarning { lines.append(warning) }
            lines.append(contentsOf: problemLines)
        } else {
            lines.append(unavailableLine)
        }
        if let updated = updatedLine() { lines.append(updated) }
        return lines.joined(separator: "\n")
    }

    /// How old the numbers are. For Claude this is when the status line last wrote the snapshot,
    /// not when the app re-read it, so a stale export is visible.
    private func updatedLine() -> String? {
        // Claude without a file date gets no line: the time of the app's own re-read would say
        // "just now" about a snapshot that may be days old.
        guard let updated = window?.updatedAt ?? (provider == .claude ? nil : lastFetch) else { return nil }
        return Formatting.updatedAgo(Date().timeIntervalSince(updated), language: language)
    }

    func accessibilityText(schedule: WorkSchedule) -> String {
        let name = provider.displayName
        let label = provider.isCursor ? name : language.text("\(name) weekly limit", "Недельный лимит \(name)")
        let row = row(schedule: schedule)
        guard let pace = row.pace else { return "\(label): \(unavailableLine)" }
        let verdict = Formatting.paceVerdict(pace.status, language: language)
        let staleNote = row.stale ? language.text(". Out of date", ". Данные устарели") : ""
        if provider.isCursor {
            let used = Formatting.percent(pace.used)
            let elapsed = Formatting.percent(pace.elapsed)
            let status = language.text("\(used) of the limit used, \(elapsed) of work time elapsed",
                                       "Израсходовано \(used) лимита, прошло \(elapsed) рабочего времени")
            return "\(label): \(status). \(verdict)" + staleNote
        }
        let used = pace.usedUnits
        let elapsed = pace.elapsedUnits
        let status = language.text("\(used) out of 7 quota units used, \(elapsed) out of 7 work-time units elapsed",
                                   "Израсходовано \(used) из 7 долей лимита, прошло \(elapsed) из 7 долей рабочего времени")
        return "\(label): \(status). \(verdict)" + staleNote
    }

    /// Lines for the menu.
    /// The same warnings as the tooltip, in the same cases.
    func detailLines(schedule: WorkSchedule) -> [String] {
        var lines: [String]
        if let progress = progress(schedule: schedule) {
            lines = Formatting.tooltip(progress, calendar: .current, billingCycle: provider.isCursor).components(separatedBy: "\n")
            if let warning = staleWarning { lines.append(warning) }
            lines.append(contentsOf: problemLines)
        } else {
            lines = [unavailableLine]
        }
        if let updated = updatedLine() { lines.append(updated) }
        return lines
    }

    private var loading: String { language.text("Loading…", "Загрузка…") }

    private var unavailableLine: String {
        if window?.isExpired(at: Date()) == true {
            return language.text("Waiting for a reading after reset", "Ждём замер после сброса")
        }
        return lastError ?? fallbackLine ?? loading
    }

    private var fallbackLine: String? {
        fallbackNote.map { language.text("Live limit unavailable: \($0)", "Живой лимит недоступен: \($0)") }
    }

    /// Shown under the numbers: an error is a warning, a fallback only a note.
    private var problemLines: [String] {
        if let lastError { return ["⚠︎ \(lastError)"] }
        return fallbackLine.map { ["ⓘ " + $0] } ?? []
    }

    private func progress(schedule: WorkSchedule) -> WeekProgress? {
        guard let window else { return nil }
        let now = Date()
        guard !window.isExpired(at: now) else { return nil }
        return WeekProgress(utilization: window.utilization / 100, resetsAt: window.resetsAt,
                            now: now, schedule: schedule, calendar: .current, startsAt: window.startsAt)
    }
}
