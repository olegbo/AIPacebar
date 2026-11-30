import Foundation

/// One rate-limit window as reported by a provider.
public struct LimitWindow: Equatable, Sendable {
    public static let weekMinutes = 7 * 24 * 60

    /// Percent of the limit spent, 0...100.
    public let utilization: Double
    public let resetsAt: Date

    public init(utilization: Double, resetsAt: Date) {
        self.utilization = utilization
        self.resetsAt = resetsAt
    }

    public func isExpired(at now: Date) -> Bool { now >= resetsAt }

    /// The window in effect at `now`. Once the reset time has passed the old numbers
    /// no longer apply, so until fresh data arrives assume a new, untouched week.
    public func current(at now: Date) -> LimitWindow {
        guard isExpired(at: now) else { return self }
        let week = TimeInterval(Self.weekMinutes * 60)
        let periods = (now.timeIntervalSince(resetsAt) / week).rounded(.down) + 1
        return LimitWindow(utilization: 0, resetsAt: resetsAt.addingTimeInterval(periods * week))
    }
}
