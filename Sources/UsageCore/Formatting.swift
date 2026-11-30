import Foundation

public enum Formatting {
    /// "2/7", "2.5/7" — days of the weekly limit spent.
    public static func barTitle(usedDays: Double) -> String {
        "\(days(usedDays))/7"
    }

    public static func days(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

    public static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// "3д 4ч", "5ч 30м", "12м".
    public static func duration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(max(0, seconds) / 60)
        let d = totalMinutes / 1440, h = (totalMinutes % 1440) / 60, m = totalMinutes % 60
        if d > 0 { return "\(d)д \(h)ч" }
        if h > 0 { return m > 0 ? "\(h)ч \(m)м" : "\(h)ч" }
        return "\(m)м"
    }

    public static func hours(_ seconds: TimeInterval) -> String {
        days(seconds / 3600) + "ч"
    }

    public static func tooltip(_ p: WeekProgress, calendar: Calendar) -> String {
        let resetFormatter = DateFormatter()
        resetFormatter.calendar = calendar
        resetFormatter.timeZone = calendar.timeZone
        resetFormatter.locale = Locale(identifier: "ru_RU")
        resetFormatter.dateFormat = "EE d MMM, HH:mm"

        let verdict: String
        switch p.status {
        case .underPace: verdict = "Идёте в рамках рабочего темпа"
        case .slightlyOver: verdict = "Чуть быстрее рабочего темпа"
        case .overPace: verdict = "Расход заметно опережает рабочее время"
        }

        return [
            "Лимит: \(percent(p.utilization)) (\(barTitle(usedDays: p.usedDays)))",
            "Прошло недели: \(barTitle(usedDays: p.elapsedDays))",
            "Рабочего времени: \(hours(p.workedSeconds)) из \(hours(p.totalWorkSeconds)) "
                + "(\(percent(p.workFraction)), \(barTitle(usedDays: p.paceDays)))",
            verdict,
            "Сброс: \(resetFormatter.string(from: p.resetsAt)) (через \(duration(p.timeUntilReset)))",
        ].joined(separator: "\n")
    }
}
