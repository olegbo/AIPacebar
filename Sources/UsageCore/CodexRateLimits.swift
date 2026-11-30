import Foundation

/// Result of the `account/rateLimits/read` app-server request.
public enum CodexRateLimits {
    /// The weekly window is picked by its duration: depending on the plan it comes back
    /// as `primary` (seen with codex-cli 0.172.0) or as `secondary` next to a 5-hour window.
    public static func weeklyWindow(fromResult data: Data) throws -> LimitWindow {
        let result = try JSONDecoder().decode(Result.self, from: data)
        let snapshots = [result.rateLimitsByLimitId?["codex"] ?? nil, result.rateLimits].compactMap { $0 }
        let windows = snapshots.flatMap { [$0.primary, $0.secondary].compactMap { $0 } }

        for window in windows where window.windowDurationMins == LimitWindow.weekMinutes {
            if let resetsAt = window.resetsAt {
                return LimitWindow(utilization: window.usedPercent, resetsAt: Date(timeIntervalSince1970: resetsAt))
            }
        }
        throw UsageClientError.noWeeklyLimit
    }

    private struct Result: Decodable {
        let rateLimits: Snapshot?
        let rateLimitsByLimitId: [String: Snapshot?]?
    }

    private struct Snapshot: Decodable {
        let primary: Window?
        let secondary: Window?
    }

    private struct Window: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        /// Unix time in seconds.
        let resetsAt: Double?
    }
}
