import Testing
@testable import UsageCore

@Suite struct BarLayoutTests {
    @Test func offersEachProviderBothSeparateAndStacked() {
        #expect(BarLayout.options == [
            BarLayout(providers: [.claude], stacked: false),
            BarLayout(providers: [.codex], stacked: false),
            BarLayout(providers: [.claude, .codex], stacked: false),
            BarLayout(providers: [.claude, .codex], stacked: true),
        ])
    }

    @Test func titles() {
        #expect(BarLayout(providers: [.codex], stacked: false).title == "Codex")
        #expect(BarLayout(providers: [.claude, .codex], stacked: false).title == "Claude + Codex")
        let combined = BarLayout(providers: [.claude, .codex], stacked: true)
        #expect(combined.title(language: .english) == "Claude / Codex in one pill")
        #expect(combined.title(language: .russian) == "Claude / Codex в одной пилюле")
    }

    @Test func pillsGroupProviders() {
        #expect(BarLayout(providers: [.claude, .codex], stacked: false).pills == [[.claude], [.codex]])
        #expect(BarLayout(providers: [.claude, .codex], stacked: true).pills == [[.claude, .codex]])
    }

    @Test func providersKeepMenuBarOrderAndStackingNeedsTwo() {
        let layout = BarLayout(providers: [.codex, .claude], stacked: true)
        #expect(layout.providers == [.claude, .codex])
        #expect(BarLayout(providers: [.codex], stacked: true).stacked == false)
    }

    @Test func automaticLayoutFollowsWhatIsInstalled() {
        #expect(BarLayout.automatic(hasCodex: false, hasClaudeSnapshot: false).providers == [.claude])
        #expect(BarLayout.automatic(hasCodex: false, hasClaudeSnapshot: true).providers == [.claude])
        // A Claude pill without a snapshot would only show an error next to a working Codex.
        #expect(BarLayout.automatic(hasCodex: true, hasClaudeSnapshot: false).providers == [.codex])
        #expect(BarLayout.automatic(hasCodex: true, hasClaudeSnapshot: true).providers == [.claude, .codex])
        #expect(!BarLayout.automatic(hasCodex: true, hasClaudeSnapshot: true).stacked)
    }
}
