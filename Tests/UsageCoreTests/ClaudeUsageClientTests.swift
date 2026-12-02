import Foundation
import Testing
@testable import UsageCore

@Suite struct ClaudeUsageClientTests {
    private func withSnapshot(_ json: String? = nil, _ check: (ClaudeUsageClient) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID()).json")
        if let json { try Data(json.utf8).write(to: file) }
        defer { try? FileManager.default.removeItem(at: file) }
        try await check(ClaudeUsageClient(snapshotURL: file, now: { Date(timeIntervalSince1970: 1000) }))
    }

    @Test func readsWeeklyCounters() async throws {
        try await withSnapshot(#"{"used_percentage": 37.5,"resets_at":2000}"#) { client in
            let window = try await client.fetchWeekly()
            #expect(window.utilization == 37.5)
            #expect(window.resetsAt.timeIntervalSince1970 == 2000)
        }
    }

    @Test func reportsWhenTheSnapshotWasWritten() async throws {
        let written = Date(timeIntervalSince1970: 900)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID()).json")
        try Data(#"{"used_percentage":10,"resets_at":2000}"#.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: file.path)
        let client = ClaudeUsageClient(snapshotURL: file, now: { Date(timeIntervalSince1970: 1000) })
        #expect(try await client.fetchWeekly().updatedAt == written)
    }

    @Test func missingSnapshotPromptsSetup() async throws {
        try await withSnapshot { client in
            await #expect(throws: UsageClientError.claudeSnapshotMissing) { try await client.fetchWeekly() }
        }
    }

    @Test(arguments: [#"{}"#, #"{"used_percentage":105,"resets_at":2000}"#,
                      #"{"used_percentage":20,"resets_at":-1}"#, "not JSON"])
    func invalidSnapshots(json: String) async throws {
        try await withSnapshot(json) { client in
            await #expect(throws: UsageClientError.claudeSnapshotInvalid) { try await client.fetchWeekly() }
        }
    }

    @Test func expiredSnapshotDoesNotInventFreshUsage() async throws {
        try await withSnapshot(#"{"used_percentage":90,"resets_at":1000}"#) { client in
            await #expect(throws: UsageClientError.claudeSnapshotExpired) { try await client.fetchWeekly() }
        }
    }
}
