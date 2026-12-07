import Foundation

public enum ProviderID: String, CaseIterable, Sendable {
    case claude
    case codex
    case cursorModels
    case cursorOtherModels

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .cursorModels: return "Cursor Models"
        case .cursorOtherModels: return "Cursor Other Models"
        }
    }

    /// Short label drawn on the left of the menu bar pill.
    public var brand: PacePillView.Brand {
        switch self {
        case .claude: return .claude
        case .codex: return .codex
        case .cursorModels: return .cursorModels
        case .cursorOtherModels: return .cursorOtherModels
        }
    }

    public var badge: String { brand.label }
    public var isCursor: Bool { self == .cursorModels || self == .cursorOtherModels }
    public var supportsPhoneSync: Bool { !isCursor }
}

/// A source of a subscription limit.
public protocol UsageProvider: Sendable {
    var provider: ProviderID { get }
    func fetchLimit() async throws -> LimitWindow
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
    case cursorSignInRequired
    case cursorFolderUnavailable
    case cursorLimitUnavailable
    case cursorHTTP(Int)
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
        case .cursorSignInRequired:
            return language.text("Sign in to Cursor on this Mac, then refresh.", "Войдите в Cursor на этом Mac и нажмите «Обновить».")
        case .cursorFolderUnavailable:
            return language.text("Connect the Cursor data folder from the menu.", "Подключите папку данных Cursor через меню.")
        case .cursorLimitUnavailable:
            return language.text("Cursor does not report this limit for the signed-in account.",
                                 "Cursor не передаёт этот лимит для текущего аккаунта.")
        case .cursorHTTP(let code):
            return language.text("Cursor returned HTTP \(code).", "Cursor ответил HTTP \(code).")
        case .timeout:
            return language.text("The provider did not respond in time.", "Провайдер не ответил вовремя.")
        }
    }
}

/// Providers selected for the menu bar, in their left-to-right order.
public struct BarLayout: Equatable, Sendable {
    public let providers: [ProviderID]

    public init(providers: Set<ProviderID>) {
        self.providers = ProviderID.allCases.filter(providers.contains)
    }

    /// The default for users who have not set their own visibility.
    public static func automatic(hasCodex: Bool, hasClaudeSnapshot: Bool) -> BarLayout {
        var providers: Set<ProviderID> = hasCodex ? [.codex] : [.claude]
        if hasClaudeSnapshot { providers.insert(.claude) }
        return BarLayout(providers: providers)
    }

    public func toggling(_ provider: ProviderID) -> BarLayout {
        var selected = Set(providers)
        if selected.remove(provider) == nil { selected.insert(provider) }
        return BarLayout(providers: selected)
    }
}
