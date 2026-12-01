import AppKit
import UsageCore

/// Work hours submenu: start hour, end hour and working weekdays.
@MainActor
enum ScheduleMenu {
    final class HourChoice: NSObject {
        let isStart: Bool
        let minute: Int

        init(isStart: Bool, minute: Int) {
            self.isStart = isStart
            self.minute = minute
        }
    }

    /// Calendar weekday numbers in Monday-first order.
    private static let weekdays = [2, 3, 4, 5, 6, 7, 1]

    static func build(schedule: WorkSchedule, target: AnyObject, hourAction: Selector, dayAction: Selector) -> NSMenuItem {
        let language = AppLanguage.current
        let submenu = NSMenu()
        submenu.addItem(hours(title: language.text("Start", "Начало"), isStart: true, current: schedule.startMinute,
                              range: 0...23, target: target, action: hourAction))
        submenu.addItem(hours(title: language.text("End", "Конец"), isStart: false, current: schedule.endMinute,
                              range: 1...24, target: target, action: hourAction))
        submenu.addItem(.separator())
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.calendar = Calendar(identifier: .gregorian)
        for day in weekdays {
            let title = formatter.weekdaySymbols[day - 1].capitalized(with: language.locale)
            let item = NSMenuItem(title: title, action: dayAction, keyEquivalent: "")
            item.target = target
            item.tag = day
            item.state = schedule.workdays.contains(day) ? .on : .off
            submenu.addItem(item)
        }

        let overnight = schedule.isRoundTheClock ? language.text(" (24 hours)", " (круглосуточно)")
            : schedule.isOvernight ? language.text(" (overnight)", " (ночная смена)") : ""
        let label = language.text("Work hours", "Рабочее время")
        let title = "\(label): \(clock(schedule.startMinute))–\(clock(schedule.endMinute))\(overnight)"
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.submenu = submenu
        return root
    }

    private static func hours(title: String, isStart: Bool, current: Int, range: ClosedRange<Int>,
                              target: AnyObject, action: Selector) -> NSMenuItem {
        let submenu = NSMenu()
        for hour in range {
            let item = NSMenuItem(title: clock(hour * 60), action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = HourChoice(isStart: isStart, minute: hour * 60)
            item.state = hour * 60 == current ? .on : .off
            submenu.addItem(item)
        }
        let root = NSMenuItem(title: "\(title): \(clock(current))", action: nil, keyEquivalent: "")
        root.submenu = submenu
        return root
    }

    private static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}
