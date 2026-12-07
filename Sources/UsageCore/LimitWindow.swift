import Foundation

/// One rate-limit window as reported by a provider.
public struct LimitWindow: Equatable, Sendable {
    public static let weekMinutes = 7 * 24 * 60

    /// Percent of the limit spent, 0...100.
    public let utilization: Double
    public let resetsAt: Date
    public let startsAt: Date?
    /// When the source itself last refreshed these numbers, if it differs from the fetch time
    /// (a snapshot file can be re-read long after it was written).
    public let updatedAt: Date?

    public init(utilization: Double, resetsAt: Date, updatedAt: Date? = nil, startsAt: Date? = nil) {
        self.utilization = utilization
        self.resetsAt = resetsAt
        self.updatedAt = updatedAt
        self.startsAt = startsAt
    }

    /// Past this age the numbers are shown as outdated: the Claude snapshot stops changing
    /// whenever Claude Code runs without its terminal UI, and a failing source keeps old data.
    public static let staleAfter: TimeInterval = 3 * 3600

    public func isExpired(at now: Date) -> Bool { now >= resetsAt }

    public func isStale(at now: Date) -> Bool {
        guard let updatedAt else { return false }
        return now.timeIntervalSince(updatedAt) > Self.staleAfter
    }

    /// Whether these numbers from a fallback source may replace `shown`. Never when their own
    /// week has ended. Otherwise when nothing current is shown (no data, an ended week, data
    /// without a date that can't be compared) or when these are newer.
    public func mayReplace(_ shown: LimitWindow?, at now: Date) -> Bool {
        guard !isExpired(at: now) else { return false }
        guard let shown, !shown.isExpired(at: now), let shownAt = shown.updatedAt else { return true }
        return (updatedAt ?? .distantPast) > shownAt
    }

    /// The window in effect at `now`. Once the reset time has passed the old numbers
    /// no longer apply, so until fresh data arrives assume a new, untouched week.
    public func current(at now: Date) -> LimitWindow {
        guard isExpired(at: now) else { return self }
        let week = TimeInterval(Self.weekMinutes * 60)
        let periods = (now.timeIntervalSince(resetsAt) / week).rounded(.down) + 1
        return LimitWindow(utilization: 0, resetsAt: resetsAt.addingTimeInterval(periods * week), updatedAt: updatedAt)
    }
}
