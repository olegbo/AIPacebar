import Foundation

public enum AppLanguage: String, Sendable {
    case english = "en"
    case russian = "ru"

    /// A secondary preference never overrides the language used by macOS.
    /// Unsupported primary languages always fall back to English.
    public static func resolve(preferredLanguages: [String]) -> Self {
        guard let primary = preferredLanguages.first else { return .english }
        let language = Locale(identifier: primary).language.languageCode?.identifier
        return language == "ru" ? .russian : .english
    }

    public static let current = resolve(preferredLanguages: Locale.preferredLanguages)

    public var locale: Locale {
        Locale(identifier: self == .russian ? "ru_RU" : "en_US")
    }

    public func text(_ english: @autoclosure () -> String, _ russian: @autoclosure () -> String) -> String {
        self == .russian ? russian() : english()
    }
}
