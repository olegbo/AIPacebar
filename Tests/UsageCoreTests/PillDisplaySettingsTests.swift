import Foundation
import Testing
@testable import UsageCore

@Suite struct PillDisplaySettingsTests {
    @Test func roundTripUsesTheMacScheduleAndTimeZone() throws {
        let macZone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        let original = PillDisplaySettings(providers: ["claude"], schedule: .standard, timeZone: macZone)
        let received = try JSONDecoder().decode(PillDisplaySettings.self, from: JSONEncoder().encode(original))
        #expect(received == original)
        #expect(received.calendar.timeZone == macZone)
        // Monday 12:00 in Sao Paulo, two hours into the work day.
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-07T15:00:00Z"))
        let start = now.addingTimeInterval(-12 * 3600)
        let reset = start.addingTimeInterval(PacePill.duration)
        let usedPercent = (0.8 / 7) * 100
        let expected = WeekProgress(utilization: usedPercent / 100, resetsAt: reset, now: now,
                                    schedule: original.schedule, calendar: original.calendar).workPacePill
        let actual = received.pace(usedPercent: usedPercent, resetAt: reset, date: now)
        #expect(actual == expected)
        #expect(actual?.label == "0.8 vs 0.3/7")
    }

    @Test func explicitEmptySelectionAndLegacyZeroScheduleRoundTrip() throws {
        let schedule = WorkSchedule(startMinute: 600, endMinute: 600, workdays: [2], hasNoWorkingTime: true)
        let original = PillDisplaySettings(providers: [], schedule: schedule, timeZone: .gmt)
        let restored = try JSONDecoder().decode(PillDisplaySettings.self, from: JSONEncoder().encode(original))
        #expect(restored.providers.isEmpty)
        #expect(restored.schedule == schedule)
    }
}
