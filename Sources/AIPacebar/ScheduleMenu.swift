import AppKit
import UsageCore

/// "Рабочее время" submenu: start hour, end hour and working weekdays.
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
    private static let days: [(weekday: Int, title: String)] = [
        (2, "Понедельник"), (3, "Вторник"), (4, "Среда"), (5, "Четверг"),
        (6, "Пятница"), (7, "Суббота"), (1, "Воскресенье"),
    ]

    static func build(schedule: WorkSchedule, target: AnyObject, hourAction: Selector, dayAction: Selector) -> NSMenuItem {
        let submenu = NSMenu()
        submenu.addItem(hours(title: "Начало", isStart: true, current: schedule.startMinute,
                              range: 0...23, target: target, action: hourAction))
        submenu.addItem(hours(title: "Конец", isStart: false, current: schedule.endMinute,
                              range: 1...24, target: target, action: hourAction))
        submenu.addItem(.separator())
        for day in days {
            let item = NSMenuItem(title: day.title, action: dayAction, keyEquivalent: "")
            item.target = target
            item.tag = day.weekday
            item.state = schedule.workdays.contains(day.weekday) ? .on : .off
            submenu.addItem(item)
        }

        let overnight = schedule.isOvernight ? " (ночная смена)" : ""
        let title = "Рабочее время: \(clock(schedule.startMinute))–\(clock(schedule.endMinute))\(overnight)"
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
