import Foundation
import Testing
@testable import UsageCore

@Suite struct WeekProgressTests {
    let schedule = WorkSchedule(startMinute: 10 * 60, endMinute: 19 * 60, workdays: [2, 3, 4, 5, 6])

    func progress(utilization: Double, now: Date, resetsAt: Date) -> WeekProgress {
        WeekProgress(utilization: utilization, resetsAt: resetsAt, now: now, schedule: schedule, calendar: utc)
    }

    @Test func usedDaysAreUtilizationTimesSeven() {
        let p = progress(utilization: 2.0 / 7.0, now: date(30, 12), resetsAt: date(30, 0).addingTimeInterval(7 * 86400))
        #expect(abs(p.usedDays - 2) < 1e-9)
    }

    @Test func windowStartsSevenDaysBeforeReset() {
        let reset = date(30, 0).addingTimeInterval(7 * 86400)
        let p = progress(utilization: 0, now: date(30, 12), resetsAt: reset)
        #expect(p.windowStart == date(30, 0))
        #expect(abs(p.elapsedDays - 0.5) < 1e-9)
    }

    @Test func workPaceUsesWorkingTimeOnly() {
        // Window Mon 00:00 .. next Mon 00:00, now Tue 19:00 => 2 of 5 working days done.
        let p = progress(utilization: 0.1, now: date(31, 19), resetsAt: date(30, 0).addingTimeInterval(7 * 86400))
        #expect(p.workedSeconds == 18 * 3600)
        #expect(p.totalWorkSeconds == 45 * 3600)
        #expect(abs(p.workFraction - 0.4) < 1e-9)
        #expect(abs(p.paceDays - 2.8) < 1e-9)
    }

    @Test func macPillShowsScheduledHoursOnBothTheBarAndTheLabel() throws {
        let reset = date(30, 0).addingTimeInterval(7 * 86400)
        let p = progress(utilization: 0.8 / 7, now: date(30, 12), resetsAt: reset)
        let pill = try #require(p.workPacePill)
        #expect(abs(pill.elapsed - 2.0 / 45) < 1e-9)
        #expect(pill.label == "0.8 vs 0.3/7")
        #expect(pill.elapsed != p.elapsedFraction)
    }

    @Test func macPillDoesNotAdvanceOutsideScheduledHours() {
        let start = date(30, 0)
        let reset = start.addingTimeInterval(7 * 86400)
        let evening = progress(utilization: 0.2, now: date(30, 19), resetsAt: reset)
        let overnight = progress(utilization: 0.2, now: date(31, 8), resetsAt: reset)
        #expect(evening.workPacePill == overnight.workPacePill)
        let fridayEvening = start.addingTimeInterval(4 * 86400 + 19 * 3600)
        let sunday = start.addingTimeInterval(6 * 86400 + 12 * 3600)
        #expect(progress(utilization: 0.2, now: fridayEvening, resetsAt: reset).workPacePill
                == progress(utilization: 0.2, now: sunday, resetsAt: reset).workPacePill)
        #expect(progress(utilization: 0.2, now: reset, resetsAt: reset).workPacePill == nil)
    }

    @Test func statusComparesUsageWithWorkPace() {
        let reset = date(30, 0).addingTimeInterval(7 * 86400)
        #expect(progress(utilization: 0.2, now: date(31, 19), resetsAt: reset).status == .underPace)
        #expect(progress(utilization: 0.45, now: date(31, 19), resetsAt: reset).status == .onPace)
        #expect(progress(utilization: 0.46, now: date(31, 19), resetsAt: reset).status == .overPace)
        #expect(progress(utilization: 0.8, now: date(31, 19), resetsAt: reset).status == .overPace)
    }

    @Test func noWorkingTimeFallsBackToCalendarTime() {
        let lazy = WorkSchedule(startMinute: 600, endMinute: 1140, workdays: [])
        let p = WeekProgress(utilization: 0, resetsAt: date(30, 0).addingTimeInterval(7 * 86400),
                             now: date(30, 12), schedule: lazy, calendar: utc)
        #expect(abs(p.workFraction - 0.5 / 7) < 1e-9)
        #expect(p.workPacePill?.elapsed == 0)
    }

    @Test func utilizationIsClamped() {
        let p = progress(utilization: 1.4, now: date(30, 12), resetsAt: date(30, 0).addingTimeInterval(7 * 86400))
        #expect(p.utilization == 1)
    }
}
