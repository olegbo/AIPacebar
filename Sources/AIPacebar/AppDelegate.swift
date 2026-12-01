import AppKit
import ServiceManagement
import UsageCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let fetchInterval: TimeInterval = 5 * 60
    private static let redrawInterval: TimeInterval = 60

    private let language = AppLanguage.current
    private let store = SettingsStore()
    private lazy var schedule = store.loadSchedule()
    /// Only providers visible in the bar are polled.
    private var states: [ProviderID: ProviderState] = [:]
    private var pills: [PillItem] = []
    private var layout = BarLayout(providers: [.claude], stacked: false)
    private var timers: [Timer] = []
    #if AIPACEBAR_APP_STORE
    private var codexAuthTask: Task<Void, Never>?
    /// Decides between "Sign in" and "Sign out" in the menu; nil until the first check.
    /// Only this app signs its isolated Codex home in or out, so checking at launch and
    /// updating after those actions keeps it current.
    private var codexSignedIn: Bool?
    private var liveLayout: BarLayout?
    private var welcomeWindow: NSWindow?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        apply(store.loadLayout() ?? Self.defaultLayout())

        // Common modes keep the timers firing while a menu is open.
        timers = [
            Timer(timeInterval: Self.fetchInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshAll() }
            },
            Timer(timeInterval: Self.redrawInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            },
        ]
        timers.forEach { RunLoop.main.add($0, forMode: .common) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAll() }
        }
        #if AIPACEBAR_APP_STORE
        Task { @MainActor [weak self] in
            let signedIn = try? await StoreAccess.codexClient.isSignedIn()
            // A sign-in or sign-out finished meanwhile already set the fresher value.
            if let self, self.codexSignedIn == nil { self.codexSignedIn = signedIn }
        }
        if !UserDefaults.standard.bool(forKey: "store.welcomeShown") {
            UserDefaults.standard.set(true, forKey: "store.welcomeShown")
            showWelcome()
        }
        #endif
    }

    private static func defaultLayout() -> BarLayout {
        #if AIPACEBAR_APP_STORE
        return BarLayout(providers: [.codex], stacked: false)
        #else
        let hasCodex = CodexLocator().locate() != nil
        let hasClaudeSnapshot = FileManager.default.isReadableFile(atPath: ClaudeUsageClient.defaultSnapshotURL.path)
        var providers: Set<ProviderID> = hasCodex ? [.codex] : [.claude]
        if hasClaudeSnapshot { providers.insert(.claude) }
        return BarLayout(providers: providers, stacked: false)
        #endif
    }

    private func client(for provider: ProviderID) -> UsageProvider {
        #if AIPACEBAR_APP_STORE
        if liveLayout != nil { return DemoUsageProvider(provider: provider) }
        switch provider {
        case .claude: return ClaudeUsageClient(readSnapshot: { try StoreAccess.readClaudeSnapshot() })
        case .codex: return StoreAccess.codexClient
        }
        #else
        switch provider {
        case .claude: return ClaudeUsageClient()
        case .codex: return CodexUsageClient()
        }
        #endif
    }

    /// Recreates the pills so they keep the provider order: status items are laid out
    /// right to left, hence the reversed insertion. Data of providers that stay visible is kept.
    private func apply(_ newLayout: BarLayout) {
        layout = newLayout
        for (provider, state) in states where !newLayout.providers.contains(provider) {
            state.cancel()
            states[provider] = nil
        }
        for provider in newLayout.providers where states[provider] == nil {
            let state = ProviderState(client: client(for: provider))
            state.onChange = { [weak self] in self?.redrawAll() }
            states[provider] = state
            state.refresh()
        }

        pills.forEach { $0.remove() }
        pills = newLayout.pills.reversed().map { providers in
            let menu = NSMenu()
            menu.delegate = self
            return PillItem(providers: providers, menu: menu)
        }
        redrawAll()
    }

    private func refreshAll() {
        states.values.forEach { $0.refresh() }
    }

    private func tick() {
        states.values.forEach { $0.refreshIfExpired(minInterval: Self.redrawInterval) }
        redrawAll()
    }

    private func redrawAll() {
        for pill in pills {
            pill.redraw(states: pill.providers.compactMap { states[$0] }, schedule: schedule)
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let pill = pills.first(where: { $0.statusItem.menu === menu }) else { return }

        #if AIPACEBAR_APP_STORE
        if liveLayout != nil {
            menu.addItem(NSMenuItem(title: language.text("Demo · sample data", "Демо · пример данных"), action: nil, keyEquivalent: ""))
            menu.addItem(.separator())
        }
        #endif

        for (index, state) in pill.providers.compactMap({ states[$0] }).enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            let name = state.provider.displayName
            let header = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            header.attributedTitle = NSAttributedString(string: name, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            menu.addItem(header)
            state.detailLines(schedule: schedule).forEach { menu.addItem(NSMenuItem(title: $0, action: nil, keyEquivalent: "")) }
        }

        menu.addItem(.separator())
        menu.addItem(item(language.text("Refresh", "Обновить"), #selector(refreshClicked), key: "r"))
        menu.addItem(ScheduleMenu.build(schedule: schedule, target: self,
                                        hourAction: #selector(hourClicked(_:)),
                                        dayAction: #selector(dayClicked(_:))))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: language.text("Show in the menu bar:", "Показывать в баре:"), action: nil, keyEquivalent: ""))
        layoutOptionItems().forEach(menu.addItem)
        menu.addItem(.separator())
        #if AIPACEBAR_APP_STORE
        let hasClaudeFolder = StoreAccess.hasClaudeFolder
        if liveLayout == nil {
            // Changing the folder stays available: it is how lost folder access gets fixed.
            menu.addItem(hasClaudeFolder
                ? item(language.text("Change Claude Folder…", "Сменить папку Claude…"), #selector(selectClaudeFolder))
                : item(language.text("Choose Claude folder…", "Подключить папку Claude…"), #selector(selectClaudeFolder)))
            if codexAuthTask == nil {
                menu.addItem(codexSignedIn == true
                    ? item(language.text("Sign out of Codex", "Выйти из Codex"), #selector(signOutOfCodex))
                    : item(language.text("Sign in to Codex…", "Войти в Codex…"), #selector(signInToCodex)))
            } else {
                menu.addItem(item(language.text("Cancel Codex sign-in", "Отменить вход в Codex"), #selector(cancelCodexSignIn)))
            }
        }
        // The demo is for trying the app before connecting anything (and for App Review);
        // the setup window repeats the items above, so it opens only from Finder or first launch.
        if liveLayout != nil {
            menu.addItem(item(language.text("Exit Demo Mode", "Выйти из демо"), #selector(toggleDemo)))
        } else if codexSignedIn != true, !hasClaudeFolder {
            menu.addItem(item(language.text("Demo Mode", "Демо-режим"), #selector(toggleDemo)))
        }
        menu.addItem(item(language.text("Privacy Policy", "Политика конфиденциальности"), #selector(openPrivacyPolicy)))
        menu.addItem(.separator())
        #endif
        let login = item(language.text("Launch at Login", "Запускать при входе"), #selector(toggleLoginItem))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item(language.text("Quit", "Выход"), #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
    }

    /// Radio choice of the bar layout; at least one pill always stays visible,
    /// since it is the only way into this menu.
    private func layoutOptionItems() -> [NSMenuItem] {
        BarLayout.options.enumerated().map { index, option in
            let entry = item("    " + option.title, #selector(layoutClicked(_:)))
            entry.tag = index
            entry.state = option == layout ? .on : .off
            return entry
        }
    }

    private func item(_ title: String, _ action: Selector, key: String = "", target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target ?? self
        return item
    }

    @objc private func refreshClicked() { refreshAll() }

    #if AIPACEBAR_APP_STORE
    @objc private func openPrivacyPolicy() {
        if let url = URL(string: "https://github.com/olegbo/AIPacebar/blob/main/docs/PRIVACY.md") {
            NSWorkspace.shared.open(url)
        }
    }
    #endif

    @objc private func layoutClicked(_ sender: NSMenuItem) {
        let options = BarLayout.options
        guard options.indices.contains(sender.tag), options[sender.tag] != layout else { return }
        let chosen = options[sender.tag]
        #if AIPACEBAR_APP_STORE
        if liveLayout == nil { store.saveLayout(chosen) }
        #else
        store.saveLayout(chosen)
        #endif
        // The click comes from a pill that may be removed; let its menu finish closing first.
        DispatchQueue.main.async { self.apply(chosen) }
    }

    @objc private func hourClicked(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ScheduleMenu.HourChoice else { return }
        schedule = choice.isStart ? schedule.replacing(startMinute: choice.minute)
                                  : schedule.replacing(endMinute: choice.minute)
        scheduleChanged()
    }

    @objc private func dayClicked(_ sender: NSMenuItem) {
        schedule = schedule.togglingWorkday(sender.tag)
        scheduleChanged()
    }

    private func scheduleChanged() {
        store.saveSchedule(schedule)
        redrawAll()
    }

    #if AIPACEBAR_APP_STORE
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWelcome()
        return true
    }

    @objc private func showWelcome() {
        if welcomeWindow == nil {
            let view = StoreWelcomeView(icon: NSApp.applicationIconImage, target: self,
                                        demo: #selector(openWelcomeDemo), codex: #selector(welcomeCodex),
                                        claude: #selector(welcomeClaude))
            let window = NSWindow(contentRect: view.bounds, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.title = "AIPacebar"
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.center()
            welcomeWindow = window
        }
        (welcomeWindow?.contentView as? StoreWelcomeView)?.update(
            inDemo: liveLayout != nil, codexConnected: codexSignedIn == true, claudeConnected: StoreAccess.hasClaudeFolder)
        NSApp.activate(ignoringOtherApps: true)
        welcomeWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openWelcomeDemo() {
        welcomeWindow?.orderOut(nil)
        if liveLayout == nil { toggleDemo() }
    }

    @objc private func welcomeCodex() {
        welcomeWindow?.orderOut(nil)
        if liveLayout == nil { signInToCodex() }
    }

    @objc private func welcomeClaude() {
        welcomeWindow?.orderOut(nil)
        if liveLayout == nil { selectClaudeFolder() }
    }

    @objc private func selectClaudeFolder() {
        Task { @MainActor in
            do {
                let selection = try StoreAccess.selectClaudeFolder()
                guard selection != .cancelled else { return }
                let chosen = BarLayout(providers: Set(layout.providers + [.claude]), stacked: layout.stacked)
                store.saveLayout(chosen)
                states.removeValue(forKey: .claude)?.cancel()
                apply(chosen)
                if selection == .connectedWithoutSnapshot { warnNoClaudeSnapshot() }
            } catch {
                presentStoreError(error, title: language.text("Could not connect the Claude folder", "Не удалось подключить папку Claude"))
            }
        }
    }

    @objc private func signInToCodex() {
        guard codexAuthTask == nil else { return }
        codexAuthTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { codexAuthTask = nil }
            do {
                try await StoreAccess.codexClient.signInWithDeviceCode { [weak self] prompt in
                    guard let self else { throw CancellationError() }
                    try await self.showCodexCode(prompt)
                }
                codexSignedIn = true
                let chosen = BarLayout(providers: Set(layout.providers + [.codex]), stacked: layout.stacked)
                store.saveLayout(chosen)
                states.removeValue(forKey: .codex)?.cancel()
                apply(chosen)
            } catch {
                if !(error is CancellationError), !Task.isCancelled {
                    presentStoreError(error, title: language.text("Could not sign in to Codex", "Не удалось войти в Codex"))
                }
            }
        }
    }

    private func showCodexCode(_ prompt: CodexDevicePrompt) throws {
        try Task.checkCancellation()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = language.text("Sign in to Codex", "Вход в Codex")
        alert.informativeText = language.text("Open the official OpenAI website, sign in, and enter the one-time code.", "Откройте официальный сайт OpenAI, войдите в свой аккаунт и введите одноразовый код.")
        let code = NSTextField(labelWithString: prompt.userCode)
        code.font = .monospacedSystemFont(ofSize: 20, weight: .semibold)
        code.alignment = .center
        code.isSelectable = true
        // NSAlert keeps the accessory view's frame as given, and a fresh label is too small
        // for a 20 pt code, so size it to the whole code before attaching.
        let fitting = code.fittingSize
        code.frame = NSRect(x: 0, y: 0, width: max(fitting.width + 16, 260), height: fitting.height + 8)
        alert.accessoryView = code
        alert.addButton(withTitle: language.text("Copy Code and Open Website", "Скопировать код и открыть сайт"))
        alert.addButton(withTitle: language.text("Cancel", "Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else { throw CancellationError() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt.userCode, forType: .string)
        guard NSWorkspace.shared.open(prompt.verificationUrl) else {
            throw UsageClientError.codexBrowserFailed
        }
    }

    @objc private func cancelCodexSignIn() { codexAuthTask?.cancel() }

    @objc private func signOutOfCodex() {
        guard codexAuthTask == nil else { return }
        codexAuthTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { codexAuthTask = nil }
            do {
                try await StoreAccess.codexClient.signOut()
                codexSignedIn = false
                states.removeValue(forKey: .codex)?.cancel()
                apply(layout)
            } catch {
                if !(error is CancellationError), !Task.isCancelled {
                    presentStoreError(error, title: language.text("Could not sign out of Codex", "Не удалось выйти из Codex"))
                }
            }
        }
    }

    @objc private func toggleDemo() {
        guard codexAuthTask == nil else { return }
        DispatchQueue.main.async {
            let chosen: BarLayout
            if let liveLayout = self.liveLayout {
                chosen = liveLayout
                self.liveLayout = nil
            } else {
                self.liveLayout = self.layout
                chosen = BarLayout(providers: [.claude, .codex], stacked: true)
            }
            self.states.values.forEach { $0.cancel() }
            self.states.removeAll()
            self.apply(chosen)
        }
    }

    private func warnNoClaudeSnapshot() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = language.text("The folder is connected, but it has no Claude data yet",
                                          "Папка подключена, но данных Claude в ней пока нет")
        alert.informativeText = language.text(
            "Make sure you chose the AIPacebar folder and set up the Claude Code status line export. The data appears after Claude's first reply.",
            "Проверьте, что выбрана папка AIPacebar и в Claude Code настроен экспорт из status line. Данные появятся после первого ответа Claude.")
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func presentStoreError(_ error: Error, title: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        // Other errors (bookmarks, the picker) carry their own localized explanation.
        alert.informativeText = (error as? UsageClientError)?.description(language: language) ?? error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    #endif

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            log.error("login item toggle failed: \(String(describing: error), privacy: .public)")
            let alert = NSAlert()
            alert.messageText = language.text("Could not change launch at login", "Не удалось изменить автозапуск")
            alert.informativeText = language.text("You can manage login items in System Settings.",
                                                "Управлять автозапуском можно в Системных настройках.")
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}

#if AIPACEBAR_APP_STORE
private struct DemoUsageProvider: UsageProvider {
    let provider: ProviderID
    func fetchWeekly() async throws -> LimitWindow {
        LimitWindow(utilization: provider == .claude ? 67 : 31, resetsAt: Date().addingTimeInterval(3 * 24 * 60 * 60))
    }
}
#endif
