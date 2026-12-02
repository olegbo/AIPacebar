import Foundation

/// Reads only the weekly counters exported by the user's Claude Code status line.
public struct ClaudeUsageClient: UsageProvider {
    public let provider = ProviderID.claude

    public static var defaultSnapshotURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIPacebar/claude-weekly.json")
    }

    /// The snapshot contents and when the exporter last wrote them.
    public typealias SnapshotFile = (data: Data, modifiedAt: Date?)

    private let readSnapshot: @Sendable () throws -> SnapshotFile
    private let now: @Sendable () -> Date

    public init(snapshotURL: URL = Self.defaultSnapshotURL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(readSnapshot: { try Self.read(snapshotURL) }, now: now)
    }

    public init(readSnapshot: @escaping @Sendable () throws -> SnapshotFile, now: @escaping @Sendable () -> Date = { Date() }) {
        self.readSnapshot = readSnapshot
        self.now = now
    }

    public func fetchWeekly() async throws -> LimitWindow {
        let file: SnapshotFile
        do {
            file = try readSnapshot()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw UsageClientError.claudeSnapshotMissing
        }
        guard let value = try? JSONDecoder().decode(Snapshot.self, from: file.data),
              value.percentage.isFinite, (0...100).contains(value.percentage),
              value.reset.isFinite, value.reset > 0 else {
            throw UsageClientError.claudeSnapshotInvalid
        }
        let window = LimitWindow(utilization: value.percentage, resetsAt: Date(timeIntervalSince1970: value.reset),
                                 updatedAt: file.modifiedAt)
        guard !window.isExpired(at: now()) else { throw UsageClientError.claudeSnapshotExpired }
        return window
    }

    /// The exporter writes only valid data, so the file's modification date is when Claude Code
    /// last reported the limit: the status line runs only in the interactive terminal UI.
    public static func read(_ url: URL) throws -> SnapshotFile {
        let data = try Data(contentsOf: url)
        let modifiedAt = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return (data, modifiedAt)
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
