import Foundation

public enum ProviderID: String, CaseIterable, Sendable {
    case claude
    case codex

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        }
    }

    /// Short label drawn on the left of the menu bar pill.
    public var badge: String {
        switch self {
        case .claude: return "CL"
        case .codex: return "CX"
        }
    }
}

/// A source of the weekly subscription limit.
public protocol UsageProvider: Sendable {
    var provider: ProviderID { get }
    func fetchWeekly() async throws -> LimitWindow
}

public enum UsageClientError: LocalizedError, Equatable {
    case claudeSnapshotMissing
    case claudeSnapshotInvalid
    case claudeSnapshotExpired
    case noWeeklyLimit
    case codexNotInstalled
    case codex(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .claudeSnapshotMissing: return "Нет данных Claude. Подключите экспорт из status line Claude Code."
        case .claudeSnapshotInvalid: return "Файл лимита Claude повреждён. Обновите данные в Claude Code."
        case .claudeSnapshotExpired: return "Неделя Claude закончилась. Дождитесь новых данных из Claude Code."
        case .noWeeklyLimit: return "В ответе нет недельного лимита."
        case .codexNotInstalled: return "Codex CLI не найден. Установите его: `brew install codex`."
        case .codex(let message): return "Codex: \(message). Проверьте `codex login`."
        case .timeout: return "Провайдер не ответил вовремя."
        }
    }
}

/// What the menu bar shows: which providers, and whether they share one pill split
/// into rows (top to bottom in provider order) or get a pill each.
public struct BarLayout: Equatable, Sendable {
    /// Providers in the left-to-right (or top-to-bottom) order of the pills.
    public let providers: [ProviderID]
    public let stacked: Bool

    public init(providers: Set<ProviderID>, stacked: Bool) {
        self.providers = ProviderID.allCases.filter(providers.contains)
        self.stacked = stacked && self.providers.count > 1
    }

    public static var options: [BarLayout] {
        let all = Set(ProviderID.allCases)
        return ProviderID.allCases.map { BarLayout(providers: [$0], stacked: false) }
            + [BarLayout(providers: all, stacked: false), BarLayout(providers: all, stacked: true)]
    }

    /// Providers of each pill, left to right.
    public var pills: [[ProviderID]] {
        stacked ? [providers] : providers.map { [$0] }
    }

    public var title: String {
        let names = providers.map(\.displayName)
        return stacked ? names.joined(separator: " / ") + " в одной пилюле" : names.joined(separator: " + ")
    }
}
