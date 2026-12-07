import Testing
@testable import UsageCore

@Suite struct BarLayoutTests {
    @Test func cursorPillsToggleSeparatelyAndDoNotSyncToPhone() {
        let existing = BarLayout(providers: [.claude, .codex])
        let both = existing.toggling(.cursorModels).toggling(.cursorOtherModels)
        #expect(both.providers == [.claude, .codex, .cursorModels, .cursorOtherModels])
        #expect(both.toggling(.cursorModels).providers == [.claude, .codex, .cursorOtherModels])
        #expect(both.toggling(.cursorOtherModels).providers == [.claude, .codex, .cursorModels])
        #expect(both.providers.filter(\.supportsPhoneSync) == existing.providers)
        #expect(ProviderID.cursorModels.badge == "CM")
        #expect(ProviderID.cursorOtherModels.badge == "CO")
    }
    @Test func providersCanBeToggledIndependently() {
        let none = BarLayout(providers: [])
        let claude = none.toggling(.claude)
        let codex = none.toggling(.codex)
        let both = claude.toggling(.codex)
        #expect(claude.providers == [.claude])
        #expect(codex.providers == [.codex])
        #expect(both.providers == [.claude, .codex])
        #expect(codex.toggling(.claude) == both)
        #expect(both.toggling(.claude) == codex)
        #expect(both.toggling(.codex) == claude)
        #expect(claude.toggling(.claude) == none)
        #expect(codex.toggling(.codex) == none)
    }

    @Test func automaticLayoutFollowsWhatIsInstalled() {
        #expect(BarLayout.automatic(hasCodex: false, hasClaudeSnapshot: false).providers == [.claude])
        #expect(BarLayout.automatic(hasCodex: false, hasClaudeSnapshot: true).providers == [.claude])
        #expect(BarLayout.automatic(hasCodex: true, hasClaudeSnapshot: false).providers == [.codex])
        #expect(BarLayout.automatic(hasCodex: true, hasClaudeSnapshot: true).providers == [.claude, .codex])
    }
}
