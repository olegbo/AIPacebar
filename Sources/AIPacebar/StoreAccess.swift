#if AIPACEBAR_APP_STORE
import AppKit
import UsageCore

enum StoreAccess {
    private static let bookmarkKey = "claude.snapshotFolder.bookmark"

    @MainActor static func selectClaudeFolder() throws -> Bool {
        let language = AppLanguage.current
        let panel = NSOpenPanel()
        panel.title = language.text("Claude Snapshot Folder", "Папка снимка Claude")
        panel.message = language.text("Choose the AIPacebar folder where the Claude Code status line saves claude-weekly.json.", "Выберите папку AIPacebar, куда status line Claude Code сохраняет claude-weekly.json.")
        panel.prompt = language.text("Connect", "Подключить")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let folder = panel.url else { return false }
        defer { folder.stopAccessingSecurityScopedResource() }
        UserDefaults.standard.set(try makeBookmark(folder), forKey: bookmarkKey)
        return true
    }

    static func readClaudeSnapshot() throws -> Data {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw UsageClientError.claudeSnapshotMissing
        }
        var isStale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &isStale)
        guard folder.startAccessingSecurityScopedResource() else { throw UsageClientError.claudeSnapshotMissing }
        defer { folder.stopAccessingSecurityScopedResource() }
        if isStale, let replacement = try? makeBookmark(folder) {
            UserDefaults.standard.set(replacement, forKey: bookmarkKey)
        }
        return try Data(contentsOf: folder.appendingPathComponent("claude-weekly.json"))
    }

    static var codexClient: CodexUsageClient {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/codex-app-server")
        let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIPacebar/Codex", isDirectory: true)
        return CodexUsageClient(bundledHelper: helper, home: home)
    }

    private static func makeBookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                             includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
#endif
