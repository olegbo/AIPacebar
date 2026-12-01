import Testing
@testable import UsageCore

@Suite struct AppLanguageTests {
    @Test(arguments: ["ru", "ru-RU", "ru_BY", "ru-Cyrl-KZ"])
    func russianPrimaryLanguageUsesRussian(primary: String) {
        #expect(AppLanguage.resolve(preferredLanguages: [primary, "en-US"]) == .russian)
    }

    @Test(arguments: ["en-GB", "pt-BR", "zh-Hant", "uk-UA", "fr-FR", "de-DE"])
    func otherPrimaryLanguagesUseEnglishEvenWithRussianSecond(primary: String) {
        #expect(AppLanguage.resolve(preferredLanguages: [primary, "ru-RU"]) == .english)
    }

    @Test func missingPrimaryLanguageFallsBackToEnglish() {
        #expect(AppLanguage.resolve(preferredLanguages: []) == .english)
    }

    @Test func errorsHaveEnglishAndRussianCopy() {
        let error = UsageClientError.noWeeklyLimit
        #expect(error.description(language: .english) == "The provider did not return a weekly limit.")
        #expect(error.description(language: .russian) == "В ответе нет недельного лимита.")
    }

    @Test func lostFolderAccessAsksToReconnectInsteadOfSetup() {
        let error = UsageClientError.claudeFolderUnavailable
        #expect(error.description(language: .english).contains("Connect it again"))
        #expect(error.description(language: .russian).contains("Подключите её заново"))
    }
}
