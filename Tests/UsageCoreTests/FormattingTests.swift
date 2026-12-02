import Foundation
import Testing
@testable import UsageCore

@Suite struct FormattingTests {
    @Test func barTitleUsesOneDecimal() {
        #expect(Formatting.barTitle(usedDays: 2.04) == "2/7")
        #expect(Formatting.barTitle(usedDays: 2.46) == "2.5/7")
        #expect(Formatting.barTitle(usedDays: 7) == "7/7")
    }

    @Test func durationIsHumanReadable() {
        #expect(Formatting.duration(3 * 86400 + 4 * 3600 + 60, language: .english) == "3d 4h")
        #expect(Formatting.duration(5 * 3600 + 30 * 60, language: .english) == "5h 30m")
        #expect(Formatting.duration(59, language: .english) == "0m")
        #expect(Formatting.duration(3 * 86400 + 4 * 3600 + 60, language: .russian) == "3д 4ч")
        #expect(Formatting.duration(5 * 3600 + 30 * 60, language: .russian) == "5ч 30м")
        #expect(Formatting.duration(59, language: .russian) == "0м")
    }

    @Test func updatedAgoShowsDataAge() {
        #expect(Formatting.updatedAgo(30, language: .english) == "Updated: just now")
        #expect(Formatting.updatedAgo(26 * 3600 + 25 * 60, language: .english) == "Updated: 1d 2h ago")
        #expect(Formatting.updatedAgo(30, language: .russian) == "Обновлено: только что")
        #expect(Formatting.updatedAgo(5 * 60, language: .russian) == "Обновлено: 5м назад")
    }

    @Test func tooltipMentionsUsageAndWorkPace() {
        let schedule = WorkSchedule(startMinute: 600, endMinute: 1140, workdays: [2, 3, 4, 5, 6])
        let p = WeekProgress(utilization: 0.3, resetsAt: date(30, 0).addingTimeInterval(7 * 86400),
                             now: date(31, 19), schedule: schedule, calendar: utc)
        let english = Formatting.tooltip(p, calendar: utc, language: .english)
        #expect(english.contains("Limit used: 30% (2.1/7)"))
        #expect(english.contains("Work time: 18h of 45h (40%, 2.8/7)"))
        #expect(english.contains("Week elapsed: 1.8/7"))
        let text = Formatting.tooltip(p, calendar: utc, language: .russian)
        #expect(text.contains("Лимит: 30% (2.1/7)"))
        #expect(text.contains("Рабочего времени: 18ч из 45ч (40%, 2.8/7)"))
        #expect(text.contains("Прошло недели: 1.8/7"))
    }
}
