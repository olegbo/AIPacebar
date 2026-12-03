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
    case claudeFolderUnavailable
    case claudeAPITokenMissing
    case claudeAPIUnauthorized
    case claudeAPI(Int)
    case noWeeklyLimit
    case codexNotInstalled
    case codexLookupFailed
    case codexInvalidLoginURL
    case codexSignInFailed
    case codexBrowserFailed
    case codexNoResponse
    case codexNoLoginResponse
    case codex(String)
    case timeout

    public var errorDescription: String? {
        description(language: .current)
    }

    public func description(language: AppLanguage) -> String {
        switch self {
        case .claudeSnapshotMissing:
            return language.text("No Claude data yet. Set up the Claude Code status line export.",
                                 "Нет данных Claude. Подключите экспорт из status line Claude Code.")
        case .claudeSnapshotInvalid:
            return language.text("The Claude usage file is invalid. Refresh the data in Claude Code.",
                                 "Файл лимита Claude повреждён. Обновите данные в Claude Code.")
        case .claudeSnapshotExpired:
            return language.text("The Claude weekly window ended. Waiting for new data from Claude Code.",
                                 "Неделя Claude закончилась. Дождитесь новых данных из Claude Code.")
        case .claudeFolderUnavailable:
            return language.text("AIPacebar lost access to the Claude folder. Connect it again from the menu.",
                                 "Нет доступа к папке Claude. Подключите её заново через меню.")
        case .claudeAPITokenMissing:
            return language.text("No Claude Code sign-in found. Sign in with `claude` in Terminal.",
                                 "Не найден вход в Claude Code. Войдите через `claude` в терминале.")
        case .claudeAPIUnauthorized:
            return language.text("The Claude Code sign-in has expired. Run `claude` once to renew it.",
                                 "Вход в Claude Code истёк. Запустите `claude` один раз, чтобы он обновился.")
        case .claudeAPI(let code):
            return language.text("Anthropic answered with HTTP \(code).", "Anthropic ответил HTTP \(code).")
        case .noWeeklyLimit:
            return language.text("The provider did not return a weekly limit.", "В ответе нет недельного лимита.")
        case .codexNotInstalled:
            return language.text("Codex CLI not found. Install it with `brew install codex`.",
                                 "Codex CLI не найден. Установите его: `brew install codex`.")
        case .codexLookupFailed:
            return language.text("Could not check for Codex CLI: the shell did not answer. Choose Refresh to try again.",
                                 "Не удалось проверить, установлен ли Codex CLI: оболочка не ответила. Нажмите «Обновить», чтобы повторить.")
        case .codexInvalidLoginURL:
            return language.text("The Codex sign-in address is invalid.", "Некорректный адрес входа в Codex.")
        case .codexSignInFailed:
            return language.text("Could not finish Codex sign-in.", "Не удалось завершить вход в Codex.")
        case .codexBrowserFailed:
            return language.text("Could not open the browser.", "Не удалось открыть браузер.")
        case .codexNoResponse:
            return language.text("Codex closed without a reply.", "Codex завершился без ответа.")
        case .codexNoLoginResponse:
            return language.text("Codex closed without confirming sign-in.", "Codex завершился без подтверждения входа.")
        case .codex(let message): return "Codex: \(message)"
        case .timeout:
            return language.text("The provider did not respond in time.", "Провайдер не ответил вовремя.")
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

    /// Decision: the one rule for the layout nobody has chosen yet. Codex found: Codex, plus
    /// Claude only if its snapshot exists. No Codex: Claude, snapshot or not, since one pill
    /// must always be there.
    public static func automatic(hasCodex: Bool, hasClaudeSnapshot: Bool) -> BarLayout {
        var providers: Set<ProviderID> = hasCodex ? [.codex] : [.claude]
        if hasClaudeSnapshot { providers.insert(.claude) }
        return BarLayout(providers: providers, stacked: false)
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
        title(language: .current)
    }

    public func title(language: AppLanguage) -> String {
        let names = providers.map(\.displayName)
        let combined = names.joined(separator: " / ")
        return stacked ? language.text("\(combined) in one pill", "\(combined) в одной пилюле") : names.joined(separator: " + ")
    }
}
