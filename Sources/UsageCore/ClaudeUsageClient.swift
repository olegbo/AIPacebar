import Foundation

/// Reads only the weekly counters exported by the user's Claude Code status line.
public struct ClaudeUsageClient: UsageProvider {
    public let provider = ProviderID.claude

    public static var defaultSnapshotURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIPacebar/claude-weekly.json")
    }

    private let readSnapshot: @Sendable () throws -> Data
    private let now: @Sendable () -> Date

    public init(snapshotURL: URL = Self.defaultSnapshotURL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(readSnapshot: { try Data(contentsOf: snapshotURL) }, now: now)
    }

    public init(readSnapshot: @escaping @Sendable () throws -> Data, now: @escaping @Sendable () -> Date = { Date() }) {
        self.readSnapshot = readSnapshot
        self.now = now
    }

    public func fetchWeekly() async throws -> LimitWindow {
        let data: Data
        do {
            data = try readSnapshot()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw UsageClientError.claudeSnapshotMissing
        }
        guard let value = try? JSONDecoder().decode(Snapshot.self, from: data),
              value.percentage.isFinite, (0...100).contains(value.percentage),
              value.reset.isFinite, value.reset > 0 else {
            throw UsageClientError.claudeSnapshotInvalid
        }
        let window = LimitWindow(utilization: value.percentage, resetsAt: Date(timeIntervalSince1970: value.reset))
        guard !window.isExpired(at: now()) else { throw UsageClientError.claudeSnapshotExpired }
        return window
    }

    private struct Snapshot: Decodable {
        let percentage: Double
        let reset: TimeInterval

        enum CodingKeys: String, CodingKey {
            case percentage = "used_percentage"
            case reset = "resets_at"
        }
    }
}
