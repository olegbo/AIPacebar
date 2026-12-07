#if AIPACEBAR_APP_STORE
import AppKit
import os
import UsageCore

enum StoreAccessError: Error {
    case panelUnavailable
    case bookmarkFailed

    /// Takes the caller's language so the text matches the alert title next to it.
    func description(language: AppLanguage) -> String {
        switch self {
        case .panelUnavailable:
            return language.text(
                "macOS could not show the folder picker. Quit AIPacebar, open it again and retry.",
                "macOS не смогла показать окно выбора папки. Закройте AIPacebar, откройте снова и повторите.")
        case .bookmarkFailed:
            return language.text(
                "macOS did not let AIPacebar remember this folder. Choose it again.",
                "macOS не дала AIPacebar запомнить эту папку. Выберите её ещё раз.")
        }
    }
}

enum StoreAccess {
    enum FolderSelection {
        case cancelled
        case connected
        /// Saved, but the folder has no snapshot yet: a wrong folder or no export so far.
        case connectedWithoutSnapshot
    }

    /// A quicker `.cancel` means the picker never appeared. Not measured yet: every cancel logs
    /// its timing (see selectClaudeFolder), so adjust this from real numbers for a failed picker
    /// and for an immediate Escape.
    private static let instantCancel: TimeInterval = 0.5
    /// A stale bookmark is retried on every refresh; one log entry per session is enough.
    private static let staleRefreshFailureLogged = OSAllocatedUnfairLock(initialState: false)
    private static let bookmarkKey = "claude.snapshotFolder.bookmark"
    private static let cursorBookmarkKey = "cursor.sessionFolder.bookmark"
    private static let snapshotName = "claude-weekly.json"

    static var hasClaudeFolder: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    /// Where the status line exporter writes. Inside the sandbox FileManager points into the
    /// app container, so the folder is built from the real home directory.
    private static var exportFolder: URL? {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent("AIPacebar", isDirectory: true)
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
        // Decision: the picker opens inside the export folder itself, with no existence check.
        // - ~/Library is hidden in Finder, so the user can't be asked to browse there.
        // - When the folder exists (the exporter has run), "Connect" with nothing selected picks
        //   it: one click, which is the point of this flow.
        // - When it doesn't exist yet, there is nothing to connect wherever the picker opens, so
        //   opening at the parent (Application Support) instead would gain nothing and cost every
        //   other user an extra step.
        // - The sandbox can't see outside the container, so an existence check here would always
        //   fail; where the picker lands for a missing folder is left to macOS.
        // Do not change this to the parent folder or add a check without testing a sandboxed build.
        panel.directoryURL = exportFolder
        NSApp.activate(ignoringOtherApps: true)
        // When the picker service can't verify the app (e.g. the bundle was rebuilt while the
        // app kept running), runModal returns .cancel at once instead of reporting an error.
        let shownAt = Date()
        let response = panel.runModal()
        let elapsed = Date().timeIntervalSince(shownAt)
        if response == .cancel {
            // .notice, not .info: .info entries are dropped from `log show` and sysdiagnose.
            log.notice("folder picker cancelled after \(elapsed, format: .fixed(precision: 3), privacy: .public) s")
            if elapsed < instantCancel { throw StoreAccessError.panelUnavailable }
        }
        // The picker already granted access to its URL; this code never started access itself,
        // so it does not stop it either.
        guard response == .OK, let folder = panel.url else { return .cancelled }
        // Checked now, while the picker's access certainly holds (verifyBookmark stops an access).
        let hasSnapshot = FileManager.default.fileExists(atPath: folder.appendingPathComponent(snapshotName).path)
        // Decision: a folder that has a snapshot, or is the default export folder, connects
        // straight away; any other folder needs the user's confirmation.
        // - With a snapshot any name is fine: the exporter can write to a custom folder, and
        //   the App Review notes use one.
        // - An empty custom folder can be right too (export set up, no reply from Claude yet),
        //   so it is not refused.
        // - But it can also be an accident: if the export folder is missing, macOS opens the
        //   picker somewhere else, and "Connect" with nothing selected returns whatever
        //   unrelated folder it is showing. Hence the question instead of a silent save.
        // Symlinks are resolved on both sides: a home folder reached through one gives two
        // different strings for the same place.
        let isDefaultFolder = folder.resolvingSymlinksInPath().path == exportFolder?.resolvingSymlinksInPath().path
        var confirmedEmpty = false
        if !hasSnapshot, !isDefaultFolder {
            guard confirmFolderWithoutSnapshot(folder, language: language) else { return .cancelled }
            confirmedEmpty = true
        }
        let bookmark: Data
        do {
            bookmark = try makeBookmark(folder)
        } catch {
            logFailure("bookmark creation failed", error)
            throw StoreAccessError.bookmarkFailed
        }
        // The picker's access hides a broken bookmark until the next launch, so the bookmark
        // is checked now. Decision: a failed check is only logged (by verifyBookmark) and the
        // bookmark is saved anyway. The check has not been confirmed on a sandboxed build; if
        // it fails there for a good bookmark, refusing to save would make connecting
        // impossible, while saving a bad one only brings the "connect again" message later.
        try? verifyBookmark(bookmark)
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        // A user who just confirmed an empty folder has been told already; no second warning.
        return hasSnapshot || confirmedEmpty ? .connected : .connectedWithoutSnapshot
    }

    @MainActor private static func confirmFolderWithoutSnapshot(_ folder: URL, language: AppLanguage) -> Bool {
        let alert = NSAlert()
        alert.messageText = language.text("“\(folder.lastPathComponent)” has no Claude data yet",
                                          "В папке «\(folder.lastPathComponent)» пока нет данных Claude")
        alert.informativeText = language.text(
            "Connect it only if your Claude Code status line export writes to this folder. By default the export writes to AIPacebar inside Application Support; if that folder isn't there, set up the export first.",
            "Подключайте её, только если экспорт из status line Claude Code пишет именно сюда. По умолчанию экспорт пишет в AIPacebar внутри Application Support; если такой папки нет, сначала настройте экспорт.")
        alert.addButton(withTitle: language.text("Connect Anyway", "Всё равно подключить"))
        alert.addButton(withTitle: language.text("Cancel", "Отмена"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func readClaudeSnapshot() throws -> ClaudeUsageClient.SnapshotFile {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw UsageClientError.claudeSnapshotMissing
        }
        var isStale = false
        // The folder was moved, deleted or its permission revoked: only reconnecting helps.
        // The cause is logged, since the user only sees the generic "connect again" message.
        let folder: URL
        do {
            folder = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &isStale)
        } catch {
            logFailure("bookmark resolution failed", error)
            throw UsageClientError.claudeFolderUnavailable
        }
        guard folder.startAccessingSecurityScopedResource() else {
            log.error("security-scoped access denied for the Claude folder")
            throw UsageClientError.claudeFolderUnavailable
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        if isStale {
            // The old bookmark still resolves, so a failed refresh isn't fatal yet.
            do {
                UserDefaults.standard.set(try makeBookmark(folder), forKey: bookmarkKey)
            } catch {
                let alreadyLogged = staleRefreshFailureLogged.withLock { logged in
                    defer { logged = true }
                    return logged
                }
                if !alreadyLogged { logFailure("stale bookmark refresh failed", error) }
            }
        }
        do {
            return try ClaudeUsageClient.read(folder.appendingPathComponent(snapshotName))
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            // Access was granted but the read is refused (e.g. the folder was replaced).
            logFailure("snapshot read refused", error)
            throw UsageClientError.claudeFolderUnavailable
        }
    }

    static var codexClient: CodexUsageClient {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/codex-app-server")
        let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIPacebar/Codex", isDirectory: true)
        return CodexUsageClient(bundledHelper: helper, home: home)
    }

    @MainActor static func selectCursorFolder() throws -> Bool {
        let language = AppLanguage.current
        let panel = NSOpenPanel()
        panel.title = language.text("Cursor Data Folder", "Папка данных Cursor")
        panel.message = language.text("Choose the Cursor globalStorage folder. AIPacebar reads the Cursor sign-in from it to check your limits.",
                                      "Выберите папку Cursor globalStorage. AIPacebar использует данные входа из этой папки для проверки лимитов.")
        panel.prompt = language.text("Connect", "Подключить")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if let home = getpwuid(getuid())?.pointee.pw_dir {
            panel.directoryURL = CursorLocalSession.folder(inHome: URL(fileURLWithPath: String(cString: home), isDirectory: true))
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let folder = panel.url else { return false }
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(CursorLocalSession.databaseName).path) else {
            throw UsageClientError.cursorFolderUnavailable
        }
        UserDefaults.standard.set(try makeBookmark(folder), forKey: cursorBookmarkKey)
        return true
    }

    static func readCursorToken() throws -> String {
        guard let bookmark = UserDefaults.standard.data(forKey: cursorBookmarkKey) else {
            throw UsageClientError.cursorFolderUnavailable
        }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                   relativeTo: nil, bookmarkDataIsStale: &stale),
              folder.startAccessingSecurityScopedResource() else { throw UsageClientError.cursorFolderUnavailable }
        defer { folder.stopAccessingSecurityScopedResource() }
        if stale, let renewed = try? makeBookmark(folder) {
            UserDefaults.standard.set(renewed, forKey: cursorBookmarkKey)
        }
        return try CursorLocalSession.readToken(in: folder)
    }

    private static func verifyBookmark(_ bookmark: Data) throws {
        var isStale = false
        let resolved: URL
        do {
            resolved = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                               relativeTo: nil, bookmarkDataIsStale: &isStale)
        } catch {
            logFailure("new bookmark does not resolve", error)
            throw StoreAccessError.bookmarkFailed
        }
        // Stale is not a failure: macOS reports it for some volumes even on a new bookmark, and
        // readClaudeSnapshot refreshes stale bookmarks. Only the access and read below decide.
        if isStale { log.notice("new bookmark is already stale") }
        guard resolved.startAccessingSecurityScopedResource() else {
            log.error("new bookmark grants no security-scoped access")
            throw StoreAccessError.bookmarkFailed
        }
        defer { resolved.stopAccessingSecurityScopedResource() }
        // A real read through the resolved URL, not just a granted access.
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: resolved.path)
        } catch {
            logFailure("new bookmark can't read the folder", error)
            throw StoreAccessError.bookmarkFailed
        }
    }

    private static func makeBookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                             includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
#endif
