import Testing
@testable import UsageCore

@Suite struct BarLayoutTests {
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
