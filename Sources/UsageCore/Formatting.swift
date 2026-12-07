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

    /// "3d 4h", "5h 30m", "12m" (English).
    public static func duration(_ seconds: TimeInterval, language: AppLanguage = .current) -> String {
        let totalMinutes = Int(max(0, seconds) / 60)
        let d = totalMinutes / 1440, h = (totalMinutes % 1440) / 60, m = totalMinutes % 60
        let days = "\(d)" + language.text("d", "д")
        let hours = "\(h)" + language.text("h", "ч")
        let minutes = "\(m)" + language.text("m", "м")
        if d > 0 { return "\(days) \(hours)" }
        if h > 0 { return m > 0 ? "\(hours) \(minutes)" : hours }
        return minutes
    }

    /// Shown when the data stopped updating: the Claude snapshot changes only while Claude Code
    /// runs in Terminal, so usage through other clients does not reach it.
    public static func staleWarning(updatedAt: Date, calendar: Calendar, language: AppLanguage = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMM, HH:mm"
        let date = formatter.string(from: updatedAt)
        return language.text("Outdated: data from \(date). It updates while `claude` runs in Terminal.",
                             "Данные устарели: от \(date). Они обновляются, пока `claude` открыт в терминале.")
    }

    /// Age of the shown data, e.g. "Updated: 5m ago".
    public static func updatedAgo(_ seconds: TimeInterval, language: AppLanguage = .current) -> String {
        guard seconds >= 60 else { return language.text("Updated: just now", "Обновлено: только что") }
        let elapsed = duration(seconds, language: language)
        return language.text("Updated: \(elapsed) ago", "Обновлено: \(elapsed) назад")
    }

    public static func hours(_ seconds: TimeInterval, language: AppLanguage = .current) -> String {
        days(seconds / 3600) + language.text("h", "ч")
    }

    public static func paceVerdict(_ status: PacePill.Status, language: AppLanguage = .current) -> String {
        switch status {
        case .underPace: return language.text("Usage is below your work pace", "Расход ниже рабочего темпа")
        case .onPace: return language.text("Usage is on pace with your work schedule", "Расход идёт вровень с рабочим временем")
        case .overPace: return language.text("Usage is ahead of your work pace", "Расход опережает рабочее время")
        }
    }

    public static func tooltip(_ p: WeekProgress, calendar: Calendar, language: AppLanguage = .current,
                               billingCycle: Bool = false) -> String {
        let resetFormatter = DateFormatter()
        resetFormatter.locale = language.locale
        resetFormatter.calendar = calendar
        resetFormatter.timeZone = calendar.timeZone
        resetFormatter.dateFormat = "EE d MMM, HH:mm"

        let used = billingCycle ? percent(p.utilization) : "\(percent(p.utilization)) (\(barTitle(usedDays: p.usedDays)))"
        let elapsed = barTitle(usedDays: p.elapsedDays)
        let worked = hours(p.workedSeconds, language: language)
        let total = hours(p.totalWorkSeconds, language: language)
        let workTime = p.scheduledWorkFraction.map { fraction in
            let pace = billingCycle ? "(\(percent(fraction)))"
                : "(\(percent(fraction)), \(barTitle(usedDays: fraction * WeekProgress.daysInWindow)))"
            return language.text("Work time: \(worked) of \(total) \(pace)", "Рабочего времени: \(worked) из \(total) \(pace)")
        } ?? language.text("No work hours scheduled in this window", "В этом окне нет рабочих часов по графику")
        let reset = resetFormatter.string(from: p.resetsAt)
        let untilReset = duration(p.timeUntilReset, language: language)
        let lines = [
            language.text("Limit used: \(used)", "Лимит: \(used)"),
            billingCycle ? language.text("Billing period elapsed: \(percent(p.elapsedFraction))",
                                         "Прошло расчётного периода: \(percent(p.elapsedFraction))")
                         : language.text("Week elapsed: \(elapsed)", "Прошло недели: \(elapsed)"),
            workTime,
        ] + (p.scheduledWorkFraction == nil ? [] : [paceVerdict(p.status, language: language)]) + [
            language.text("Resets: \(reset) (in \(untilReset))", "Сброс: \(reset) (через \(untilReset))"),
        ]
        return lines.joined(separator: "\n")
    }
}
