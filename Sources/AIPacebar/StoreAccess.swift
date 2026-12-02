#if AIPACEBAR_APP_STORE
import AppKit
import UsageCore

enum StoreAccessError: LocalizedError {
    case panelUnavailable

    var errorDescription: String? {
        AppLanguage.current.text(
            "macOS could not show the folder picker. Quit AIPacebar, open it again and retry.",
            "macOS не смогла показать окно выбора папки. Закройте AIPacebar, откройте снова и повторите.")
    }
}

enum StoreAccess {
    enum FolderSelection {
        case cancelled
        case connected
        /// Saved, but the folder has no snapshot yet: a wrong folder or no export so far.
        case connectedWithoutSnapshot
    }

    /// Nobody can dismiss the picker this fast; a quicker `.cancel` means it never appeared.
    private static let instantCancel: TimeInterval = 0.5
    private static let bookmarkKey = "claude.snapshotFolder.bookmark"
    private static let snapshotName = "claude-weekly.json"

    static var hasClaudeFolder: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    /// Where the status line exporter writes. Inside the sandbox FileManager points into the
    /// app container, so the folder is built from the real home directory.
    private static var exportFolder: URL? {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent("Library/Application Support/AIPacebar", isDirectory: true)
    }

    @MainActor static func selectClaudeFolder() throws -> FolderSelection {
        let language = AppLanguage.current
        let panel = NSOpenPanel()
        panel.title = language.text("Claude Snapshot Folder", "Папка снимка Claude")
        panel.message = language.text("Choose the AIPacebar folder where the Claude Code status line saves claude-weekly.json.", "Выберите папку AIPacebar, куда status line Claude Code сохраняет claude-weekly.json.")
        panel.prompt = language.text("Connect", "Подключить")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        // Open right at the export folder (or its parent before the first export):
        // ~/Library is hidden in Finder, so it is hard to reach by hand.
        if let folder = exportFolder {
            let exists = FileManager.default.fileExists(atPath: folder.path)
            panel.directoryURL = exists ? folder : folder.deletingLastPathComponent()
        }
        NSApp.activate(ignoringOtherApps: true)
        // When the picker service can't verify the app (e.g. the bundle was rebuilt while the
        // app kept running), runModal returns .cancel at once instead of reporting an error.
        let shownAt = Date()
        let response = panel.runModal()
        if response == .cancel, Date().timeIntervalSince(shownAt) < instantCancel {
            throw StoreAccessError.panelUnavailable
        }
        guard response == .OK, let folder = panel.url else { return .cancelled }
        defer { folder.stopAccessingSecurityScopedResource() }
        UserDefaults.standard.set(try makeBookmark(folder), forKey: bookmarkKey)
        let hasSnapshot = FileManager.default.fileExists(atPath: folder.appendingPathComponent(snapshotName).path)
        return hasSnapshot ? .connected : .connectedWithoutSnapshot
    }

    static func readClaudeSnapshot() throws -> ClaudeUsageClient.SnapshotFile {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw UsageClientError.claudeSnapshotMissing
        }
        var isStale = false
        // The folder was moved, deleted or its permission revoked: only reconnecting helps.
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                    relativeTo: nil, bookmarkDataIsStale: &isStale),
              folder.startAccessingSecurityScopedResource() else { throw UsageClientError.claudeFolderUnavailable }
        defer { folder.stopAccessingSecurityScopedResource() }
        if isStale, let replacement = try? makeBookmark(folder) {
            UserDefaults.standard.set(replacement, forKey: bookmarkKey)
        }
        return try ClaudeUsageClient.read(folder.appendingPathComponent(snapshotName))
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
