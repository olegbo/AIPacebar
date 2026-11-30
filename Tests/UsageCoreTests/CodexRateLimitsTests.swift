import Foundation
import Testing
@testable import UsageCore

@Suite struct CodexRateLimitsTests {
    func parse(_ json: String) throws -> LimitWindow {
        try CodexRateLimits.weeklyWindow(fromResult: Data(json.utf8))
    }

    @Test func picksWeeklyWindowFromPrimary() throws {
        // Shape captured from codex-cli 0.172.0: the weekly limit came back as `primary`.
        let window = try parse("""
        {"rateLimits":{"limitId":"codex","primary":{"usedPercent":2,"windowDurationMins":10080,"resetsAt":1796611256},
         "secondary":null}}
        """)
        #expect(window.utilization == 2)
        #expect(window.resetsAt == Date(timeIntervalSince1970: 1_796_611_256))
    }

    @Test func picksWeeklyWindowFromSecondary() throws {
        let window = try parse("""
        {"rateLimits":{"primary":{"usedPercent":40,"windowDurationMins":300,"resetsAt":1796000000},
         "secondary":{"usedPercent":15,"windowDurationMins":10080,"resetsAt":1796611256}}}
        """)
        #expect(window.utilization == 15)
    }

    @Test func prefersCodexBucket() throws {
        let window = try parse("""
        {"rateLimits":{"primary":{"usedPercent":1,"windowDurationMins":10080,"resetsAt":1796611256}},
         "rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":7,"windowDurationMins":10080,"resetsAt":1796611256}}}}
        """)
        #expect(window.utilization == 7)
    }

    @Test func noWeeklyWindowThrows() {
        #expect(throws: UsageClientError.noWeeklyLimit) {
            try parse(#"{"rateLimits":{"primary":{"usedPercent":40,"windowDurationMins":300,"resetsAt":1}}}"#)
        }
        #expect(throws: UsageClientError.noWeeklyLimit) {
            try parse(#"{"rateLimits":{"primary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":null}}}"#)
        }
    }
}
