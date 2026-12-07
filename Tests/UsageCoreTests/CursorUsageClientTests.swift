import Foundation
import SQLite3
import Testing
@testable import UsageCore

@Suite struct CursorUsageClientTests {
    private let now = Date(timeIntervalSince1970: 1_767_225_600) // Jan 1, 2026, UTC

    @Test func decodesSeparatePercentagesAndExactCycle() throws {
        let summary = try fixture(plan: #"{"limit":2000,"autoPercentUsed":0.2,"apiPercentUsed":48.7}"#)
        let cursor = try summary.limit(for: .cursorModels, now: now)
        let other = try summary.limit(for: .cursorOtherModels, now: now)
        #expect(cursor.utilization == 0.2)
        #expect(other.utilization == 48.7)
        #expect(other.resetsAt == cursor.resetsAt)
        let start = try #require(cursor.startsAt)
        #expect(cursor.updatedAt == now)
        #expect(cursor.resetsAt.timeIntervalSince(start) == 31 * 86_400)
        let progress = WeekProgress(utilization: other.utilization / 100, resetsAt: other.resetsAt,
                                    now: now, schedule: .standard, calendar: .current, startsAt: start)
        #expect(progress.elapsedFraction == now.timeIntervalSince(start) / (31 * 86_400))
        #expect(progress.workPacePill?.percentLabel.hasPrefix("49% vs ") == true)
        let tooltip = Formatting.tooltip(progress, calendar: .current, language: .english, billingCycle: true)
        #expect(tooltip.contains("Billing period elapsed"))
        #expect(!tooltip.contains("/7"))
    }

    @Test func missingOtherQuotaDoesNotHideCursorQuota() throws {
        let summary = try fixture(plan: #"{"limit":2000,"autoPercentUsed":0,"totalPercentUsed":10}"#)
        #expect(try summary.limit(for: .cursorModels, now: now).utilization == 0)
        #expect(throws: UsageClientError.cursorLimitUnavailable) { try summary.limit(for: .cursorOtherModels, now: now) }
    }

    @Test(arguments: [
        #"{"limit":0,"autoPercentUsed":0,"apiPercentUsed":0}"#,
        #"{"enabled":false,"limit":2000,"autoPercentUsed":0}"#,
        #"{"limit":2000,"autoPercentUsed":-1}"#,
        "{}",
    ])
    func absentQuotaDoesNotLookLikeZero(_ plan: String) throws {
        let summary = try fixture(plan: plan)
        #expect(throws: UsageClientError.cursorLimitUnavailable) { try summary.limit(for: .cursorModels, now: now) }
    }

    @Test func expiredCycleDoesNotProduceAReading() throws {
        let summary = try fixture(plan: #"{"limit":2000,"autoPercentUsed":100}"#)
        let window = try summary.limit(for: .cursorModels, now: now)
        #expect(throws: UsageClientError.cursorLimitUnavailable) {
            try summary.limit(for: .cursorModels, now: window.resetsAt)
        }
    }

    @Test func acceptsOnlyUnexpiredLocalSessionWithSafeCookieCharacters() throws {
        func token(_ subject: String, expires: TimeInterval) throws -> String {
            let payload = try JSONSerialization.data(withJSONObject: ["sub": subject, "exp": expires])
                .base64EncodedString().replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            return "header.\(payload).signature"
        }
        let expiration = Date().timeIntervalSince1970 + 600
        let valid = try token("issuer|user_test", expires: expiration)
        #expect(try CursorUsageSource.cookieHeader(token: valid) == "WorkosCursorSessionToken=user_test%3A%3A\(valid)")
        let expired = try token("user_test", expires: 0)
        let invalid = try token("issuer|user;other=value", expires: expiration)
        for rejected in [expired, invalid, valid + "\r\n"] {
            #expect(throws: UsageClientError.cursorSignInRequired) { try CursorUsageSource.cookieHeader(token: rejected) }
        }
    }

    @Test func readsAccessTokenFromCursorDatabase() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: UsageClientError.cursorSignInRequired) { try CursorLocalSession.readToken(in: folder) }
        let url = folder.appendingPathComponent(CursorLocalSession.databaseName)
        var database: OpaquePointer?
        #expect(sqlite3_open(url.path, &database) == SQLITE_OK)
        let db = try #require(database)
        defer { sqlite3_close(db) }
        #expect(sqlite3_exec(db, """
            CREATE TABLE ItemTable (key TEXT PRIMARY KEY, value TEXT);
            INSERT INTO ItemTable VALUES ('cursorAuth/refreshToken', 'not-used');
            INSERT INTO ItemTable VALUES ('cursorAuth/accessToken', 'local-access');
            """, nil, nil, nil) == SQLITE_OK)
        #expect(try CursorLocalSession.readToken(in: folder) == "local-access")
    }

    private func fixture(plan: String) throws -> CursorUsageSource.Summary {
        try CursorUsageSource.decodeSummary(Data("""
            {"billingCycleStart":"2025-12-25T22:21:39.436Z","billingCycleEnd":"2026-01-25T22:21:39.436Z",
             "individualUsage":{"plan":\(plan)}}
            """.utf8))
    }
}
