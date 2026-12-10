import AppKit
import ServiceManagement
import UsageCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let fetchInterval: TimeInterval = 5 * 60
    private static let redrawInterval: TimeInterval = 60

    private let language = AppLanguage.current
    private let store = MacPreferences()
    private let cursorSource = CursorUsageSource {
        #if AIPACEBAR_APP_STORE
        try StoreAccess.readCursorToken()
        #else
        try CursorLocalSession.readToken(in: CursorLocalSession.folder(inHome: FileManager.default.homeDirectoryForCurrentUser))
        #endif
    }
    private lazy var schedule = store.loadSchedule()
    /// Only providers visible in the bar are polled.
    private var states: [ProviderID: ProviderState] = [:]
    private lazy var pill: PillItem = {
        let menu = NSMenu()
        menu.delegate = self
        return PillItem(menu: menu)
    }()
    private var layout = BarLayout(providers: [.claude])
    private var timers: [Timer] = []
    private let phoneSync = PhoneSyncPublisher()
    private var cloudActionBusy = false
    private var phoneOnlyStates: [ProviderID: ProviderState] = [:]
    #if AIPACEBAR_APP_STORE
    private var codexAuthTask: Task<Void, Never>?
    /// Decides between "Sign in" and "Sign out" in the menu; nil until the first check.
    /// Only this app signs its isolated Codex home in or out, so checking at launch and
    /// updating after those actions keeps it current.
    private var codexSignedIn: Bool?
    private var codexSignInCheck: Task<Void, Never>?
    private var liveLayout: BarLayout?
    private var welcomeWindow: NSWindow?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try store.prepare(nativeLoginEnabled: nativeLoginRegistered)
            try reconcileLoginPreference()
        } catch {
            logFailure("initializing shared settings", error)
        }
        schedule = store.loadSchedule()
        let saved = store.loadLayout()
        apply(saved ?? Self.defaultLayout())
        #if !AIPACEBAR_APP_STORE
        if saved == nil, !layout.providers.contains(.codex) { addCodexIfShellFindsIt() }
        #endif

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
        checkCodexSignInIfUnknown()
        if !UserDefaults.standard.bool(forKey: "store.welcomeShown") {
            UserDefaults.standard.set(true, forKey: "store.welcomeShown")
            showWelcome()
        }
        #endif
    }

    private static func defaultLayout() -> BarLayout {
        #if AIPACEBAR_APP_STORE
        return BarLayout(providers: [.codex])
        #else
        // Runs on the main thread at launch, so only quick checks are made here: the well-known
        // paths and the path the shell reported on an earlier launch. The slow shell lookup
        // follows in the background (addCodexIfShellFindsIt).
        return defaultLayout(hasCodex: CodexLocator.shared.locateWithoutShell() != nil)
        #endif
    }

    #if !AIPACEBAR_APP_STORE
    /// The automatic search for Codex has ended for this session: the shell said there is none,
    /// or gave no answer several times in a row. Running the user's shell profile again and
    /// again for someone who only uses Claude is not acceptable. Only Refresh in the menu or a
    /// relaunch starts it again; the locator's 30-minute retry of a miss applies to a Codex
    /// pill that is shown, not to this search.
    private var codexSearchStopped = false
    private var unansweredCodexSearches = 0
    private static let maxUnansweredCodexSearches = 3
    /// The shell run behind the last counted missing answer. After a failure the locator
    /// repeats its cached "no answer" for a while without asking the shell; those repeats are
    /// not new attempts and must not use up the limit.
    private var lastCountedShellLookup: Int?
    /// Bumped by Refresh. A search started before the click reports into an older round and is
    /// ignored, so it can't stop the search the click has just restarted.
    private var codexSearchRound = 0
    /// The round that has a search in flight, if any. Two refreshes close together (the timer
    /// and wake from sleep) must not start two searches: they would share one shell run and
    /// count its missing answer twice.
    private var runningCodexSearchRound: Int?

    /// The automatic layout as computed at launch; the rule itself is BarLayout.automatic.
    /// Mid-session it is only ever added to (see applyDefaultLayoutWithCodex).
    private static func defaultLayout(hasCodex: Bool) -> BarLayout {
        let hasClaudeSnapshot = FileManager.default.isReadableFile(atPath: ClaudeUsageClient.defaultSnapshotURL.path)
        return .automatic(hasCodex: hasCodex, hasClaudeSnapshot: hasClaudeSnapshot)
    }

    /// Codex installed outside the well-known paths (nvm, volta, asdf) is only found by asking
    /// the login shell, which can take seconds. Done off the main thread so launch isn't held up.
    private func addCodexIfShellFindsIt() {
        let round = codexSearchRound
        guard runningCodexSearchRound != round else { return }
        runningCodexSearchRound = round
        Task.detached(priority: .utility) { [weak self] in
            do {
                if try await CodexLocator.shared.locateInBackground() != nil {
                    await self?.codexSearchEnded(round: round, answered: true)
                    await self?.applyDefaultLayoutWithCodex()
                } else {
                    await self?.codexSearchEnded(round: round, answered: true)
                }
            } catch {
                // The shell gave no answer this time; a later refresh asks again, a few times.
                await self?.codexSearchEnded(round: round, answered: false)
            }
        }
    }

    private func codexSearchEnded(round: Int, answered: Bool) {
        if runningCodexSearchRound == round { runningCodexSearchRound = nil }
        guard round == codexSearchRound else { return }
        if !answered {
            let shellLookup = CodexLocator.shared.shellLookupsFinished
            guard shellLookup != lastCountedShellLookup else { return }
            lastCountedShellLookup = shellLookup
            unansweredCodexSearches += 1
        }
        if answered || unansweredCodexSearches >= Self.maxUnansweredCodexSearches { codexSearchStopped = true }
    }

    private func restartCodexSearch() {
        codexSearchRound += 1
        codexSearchStopped = false
        unansweredCodexSearches = 0
        lastCountedShellLookup = nil
    }

    private func applyDefaultLayoutWithCodex() {
        // Don't change the automatic layout while the user is interacting with the menu.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                // The user may have chosen a layout while the shell was starting; theirs wins.
                guard let self, self.store.loadLayout() == nil, !self.layout.providers.contains(.codex) else { return }
                // Decision: mid-session Codex is added to what is shown and nothing is taken
                // away; the next launch computes the automatic layout afresh and may then drop
                // a Claude pill that has no snapshot. Both alternatives were tried and are
                // worse: removing the pill now takes it away while the user may be setting up
                // its export, and keeping Claude at every launch shows Codex-only users an
                // error pill for good. A different bar after a relaunch is the lesser evil.
                let shown = Set(self.layout.providers)
                self.apply(BarLayout(providers: shown.union(Self.defaultLayout(hasCodex: true).providers)))
            }
        }
    }
    #endif

    private func client(for provider: ProviderID) -> UsageProvider {
        #if AIPACEBAR_APP_STORE
        if liveLayout != nil { return DemoUsageProvider(provider: provider) }
        switch provider {
        case .claude: return ClaudeUsageClient(readSnapshot: { try StoreAccess.readClaudeSnapshot() })
        case .codex: return StoreAccess.codexClient
        case .cursorModels, .cursorOtherModels: return CursorUsageClient(provider: provider, source: cursorSource)
        }
        #else
        switch provider {
        #if AIPACEBAR_PUBLIC_PREVIEW
        case .claude: return ClaudeUsageClient()
        #else
        // A local build can opt into the live API, with the snapshot as a fallback.
        case .claude: return ClaudeLiveClient()
        #endif
        case .codex: return CodexUsageClient()
        case .cursorModels, .cursorOtherModels: return CursorUsageClient(provider: provider, source: cursorSource)
        }
        #endif
    }

    /// Data of providers that stay visible is kept.
    private func apply(_ newLayout: BarLayout) {
        layout = newLayout
        publishPhoneDisplay()
        for (provider, state) in states where !newLayout.providers.contains(provider) {
            state.cancel()
            states[provider] = nil
        }
        for provider in newLayout.providers where states[provider] == nil {
            let state = ProviderState(client: client(for: provider))
            state.onChange = { [weak self, weak state] in
                #if AIPACEBAR_APP_STORE
                // Live Codex data proves a signed-in account, whatever the launch check said
                // (it may have failed). Demo data proves nothing.
                // Only the state in use: one dropped by a sign-out may still report a late answer.
                if let self, let state, self.states[.codex] === state, state.hasFreshData, self.liveLayout == nil {
                    self.codexSignedIn = true
                }
                #endif
                if let self, let state, self.states[provider] === state, let reading = state.phoneReading {
                    #if AIPACEBAR_APP_STORE
                    if self.liveLayout == nil { self.phoneSync.publish(reading) }
                    #else
                    self.phoneSync.publish(reading)
                    #endif
                }
                self?.redrawAll()
            }
            states[provider] = state
            state.refresh()
        }
        reconcilePhoneSources().forEach { $0.refresh() }

        redrawAll()
    }

    /// - Parameter restart: true for a refresh the user asked for; see ProviderState.refresh.
    private func refreshAll(restart: Bool = false) {
        refreshPreferences()
        publishPhoneDisplay()
        _ = reconcilePhoneSources()
        states.values.forEach { $0.refresh(restart: restart) }
        phoneOnlyStates.values.forEach { $0.refresh(restart: restart) }
        #if AIPACEBAR_APP_STORE
        checkCodexSignInIfUnknown()
        #endif
        #if !AIPACEBAR_APP_STORE
        // The launch-time shell lookup may have timed out; try again while the layout is still
        // the automatic one, until the shell gives a definite answer. The locator spaces out
        // repeated attempts.
        if store.loadLayout() == nil, !layout.providers.contains(.codex) {
            // The quick check costs nothing, so it also runs after the shell search has stopped:
            // a Codex installed later into a well-known path (brew) is still noticed.
            if CodexLocator.shared.locateWithoutShell() != nil {
                applyDefaultLayoutWithCodex()
            } else if !codexSearchStopped {
                addCodexIfShellFindsIt()
            }
        }
        #endif
    }

    private func publishPhoneDisplay() {
        #if AIPACEBAR_APP_STORE
        guard liveLayout == nil else { return }
        #endif
        phoneSync.publishDisplay(.init(providers: layout.providers.filter(\.supportsPhoneSync).map(\.rawValue),
                                       schedule: schedule, timeZone: Calendar.current.timeZone))
    }

    /// An explicitly paired phone follows both providers even when the Mac menu bar only shows one.
    private func reconcilePhoneSources() -> [ProviderState] {
        var enabled = phoneSync.isConfigured
        #if AIPACEBAR_APP_STORE
        enabled = enabled && liveLayout == nil
        #endif
        for provider in phoneOnlyStates.keys.filter({ !enabled || states[$0] != nil }) {
            phoneOnlyStates.removeValue(forKey: provider)?.cancel()
        }
        guard enabled else { return [] }
        var added: [ProviderState] = []
        for provider in ProviderID.allCases
            where provider.supportsPhoneSync && states[provider] == nil && phoneOnlyStates[provider] == nil {
            let state = ProviderState(client: client(for: provider))
            state.onChange = { [weak self, weak state] in
                guard let self, let state, self.phoneOnlyStates[provider] === state,
                      let reading = state.phoneReading else { return }
                self.phoneSync.publish(reading)
            }
            phoneOnlyStates[provider] = state
            added.append(state)
        }
        return added
    }

    #if AIPACEBAR_APP_STORE
    /// Asks Codex whether an account is signed in, until one check has succeeded. A failed
    /// check (busy system, wake from sleep) must not leave the menu without "Sign out" for the
    /// whole session, so it is repeated with the regular refreshes.
    private func checkCodexSignInIfUnknown() {
        guard codexSignedIn == nil, codexSignInCheck == nil else { return }
        codexSignInCheck = Task { @MainActor [weak self] in
            let signedIn = try? await StoreAccess.codexClient.isSignedIn()
            guard let self else { return }
            self.codexSignInCheck = nil
            // A sign-in or sign-out finished meanwhile already set the fresher value.
            if self.codexSignedIn == nil { self.codexSignedIn = signedIn }
        }
    }
    #endif

    private func tick() {
        states.values.forEach { $0.refreshIfExpired(minInterval: Self.redrawInterval) }
        phoneOnlyStates.values.forEach { $0.refreshIfExpired(minInterval: Self.redrawInterval) }
        redrawAll()
    }

    private func redrawAll() {
        pill.redraw(states: visibleStates, schedule: schedule)
    }

    private var visibleStates: [ProviderState] { layout.providers.compactMap { states[$0] } }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard pill.statusItem.menu === menu else { return }
        refreshPreferences()
        menu.removeAllItems()

        #if AIPACEBAR_APP_STORE
        if liveLayout != nil {
            menu.addItem(NSMenuItem(title: language.text("Demo · sample data", "Демо · пример данных"), action: nil, keyEquivalent: ""))
            menu.addItem(.separator())
        }
        #endif

        let visible = visibleStates
        for (index, state) in visible.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            let name = state.provider.displayName
            let header = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            header.attributedTitle = NSAttributedString(string: name, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            menu.addItem(header)
            state.detailLines(schedule: schedule).forEach { menu.addItem(NSMenuItem(title: $0, action: nil, keyEquivalent: "")) }
        }
        if visible.isEmpty {
            menu.addItem(NSMenuItem(title: "AIPacebar", action: nil, keyEquivalent: ""))
        }

        menu.addItem(.separator())
        menu.addItem(item(language.text("Refresh", "Обновить"), #selector(refreshClicked), key: "r"))
        menu.addItem(ScheduleMenu.build(schedule: schedule, target: self,
                                        hourAction: #selector(hourClicked(_:)),
                                        dayAction: #selector(dayClicked(_:))))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: language.text("Show in the menu bar", "Показывать в строке меню"), action: nil, keyEquivalent: ""))
        providerToggleItems().forEach(menu.addItem)
        menu.addItem(.separator())
        var canPair = !cloudActionBusy
        #if AIPACEBAR_APP_STORE
        canPair = canPair && liveLayout == nil
        #endif
        if canPair {
            menu.addItem(item(language.text("Connect iPhone…", "Подключить iPhone…"), #selector(connectPhone)))
            if phoneSync.isCloudConfigured {
                menu.addItem(item(language.text("Delete cloud sync data…", "Удалить данные облачной синхронизации…"),
                                  #selector(deleteCloudData)))
            }
            menu.addItem(.separator())
        }
        #if AIPACEBAR_APP_STORE
        let hasClaudeFolder = StoreAccess.hasClaudeFolder
        if liveLayout == nil {
            menu.addItem(item(language.text("Connect Cursor folder…", "Подключить папку Cursor…"),
                              #selector(selectCursorFolder)))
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
        let loginTitle = language.text("Launch at Login", "Запускать при входе")
        let login = ownsLoginItem
            ? item(loginTitle, #selector(toggleLoginItem))
            : NSMenuItem(title: loginTitle, action: nil, keyEquivalent: "")
        if store.settings.launchAtLogin ?? nativeLoginRegistered {
            login.state = !ownsLoginItem || SMAppService.mainApp.status == .enabled ? .on : .mixed
        } else {
            login.state = .off
        }
        if !ownsLoginItem {
            login.toolTip = language.text("Change this setting in the main AIPacebar app.",
                                          "Измените эту настройку в основной сборке AIPacebar.")
        }
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item(language.text("Quit", "Выход"), #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
    }

    private func providerToggleItems() -> [NSMenuItem] {
        ProviderID.allCases.map { provider in
            let entry = item(provider.displayName, #selector(providerVisibilityClicked(_:)))
            entry.representedObject = provider.rawValue
            entry.indentationLevel = 1
            entry.state = layout.providers.contains(provider) ? .on : .off
            return entry
        }
    }

    @objc private func connectPhone() {
        guard !cloudActionBusy else { return }
        if !phoneSync.isCloudConfigured {
            let alert = NSAlert()
            alert.messageText = language.text("Connect iPhone", "Подключить iPhone")
            alert.informativeText = language.text(
                "AIPacebar will send usage percentages, reset times, and your work schedule to aipacebar.olegb.dev. Your Claude and Codex credentials stay on this Mac.",
                "AIPacebar будет отправлять проценты использования, время сброса и рабочий график на aipacebar.olegb.dev. Данные входа в Claude и Codex останутся на этом Mac.")
            alert.addButton(withTitle: language.text("Continue", "Продолжить"))
            alert.addButton(withTitle: language.text("Cancel", "Отмена"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        cloudActionBusy = true
        Task {
            defer { cloudActionBusy = false }
            do {
                let code = try await phoneSync.cloudPairingCode()
                refreshAll(restart: true)
                let alert = NSAlert()
                alert.messageText = language.text("iPhone pairing code", "Код подключения iPhone")
                alert.informativeText = language.text("Paste this code into AIPacebar on your iPhone. It expires in five minutes.",
                                                      "Вставьте код в AIPacebar на iPhone. Он действует пять минут.")
                let field = NSTextField(string: code)
                field.frame = NSRect(x: 0, y: 0, width: 345, height: 25)
                field.isEditable = false
                field.isSelectable = true
                alert.accessoryView = field
                alert.addButton(withTitle: language.text("Copy code", "Скопировать код"))
                alert.addButton(withTitle: language.text("Close", "Закрыть"))
                if alert.runModal() == .alertFirstButtonReturn {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                }
            } catch {
                showCloudError()
            }
        }
    }

    @objc private func deleteCloudData() {
        guard !cloudActionBusy else { return }
        let alert = NSAlert()
        alert.messageText = language.text("Delete cloud sync data?", "Удалить данные облачной синхронизации?")
        alert.informativeText = language.text("This removes your readings and work schedule from the server and disconnects all paired iPhones.",
                                              "Сервер удалит показатели и рабочий график. Все подключённые iPhone отключатся.")
        alert.addButton(withTitle: language.text("Cancel", "Отмена"))
        alert.addButton(withTitle: language.text("Delete", "Удалить"))
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        cloudActionBusy = true
        Task {
            defer { cloudActionBusy = false }
            do { try await phoneSync.deleteCloudAccount() }
            catch { showCloudError() }
        }
    }

    private func showCloudError() {
        let alert = NSAlert()
        alert.messageText = language.text("Cloud sync is unavailable", "Облачная синхронизация недоступна")
        alert.informativeText = language.text("Check your internet connection and try again.",
                                              "Проверьте подключение к интернету и попробуйте ещё раз.")
        alert.runModal()
    }

    private func item(_ title: String, _ action: Selector, key: String = "", target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target ?? self
        return item
    }

    @objc private func refreshClicked() {
        #if !AIPACEBAR_APP_STORE
        // The user may have just installed Codex: don't answer "not found" from memory.
        // (A path that was found and still works is kept; see askShellAgain.)
        CodexLocator.shared.askShellAgain()
        restartCodexSearch()
        #endif
        refreshAll(restart: true)
    }

    #if AIPACEBAR_APP_STORE
    @objc private func openPrivacyPolicy() {
        if let url = URL(string: "https://github.com/olegbo/AIPacebar/blob/main/docs/PRIVACY.md") {
            NSWorkspace.shared.open(url)
        }
    }
    #endif

    @objc private func providerVisibilityClicked(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let provider = ProviderID(rawValue: raw) else { return }
        let chosen = layout.toggling(provider)
        do {
            #if AIPACEBAR_APP_STORE
            if liveLayout == nil { try store.saveLayout(chosen) }
            #else
            try store.saveLayout(chosen)
            #endif
            apply(chosen)
        } catch {
            showPreferencesError(error)
        }
    }

    @objc private func hourClicked(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? ScheduleMenu.HourChoice else { return }
        scheduleChanged(choice.isStart ? schedule.replacing(startMinute: choice.minute)
                                       : schedule.replacing(endMinute: choice.minute))
    }

    @objc private func dayClicked(_ sender: NSMenuItem) {
        scheduleChanged(schedule.togglingWorkday(sender.tag))
    }

    private func scheduleChanged(_ newSchedule: WorkSchedule) {
        do {
            try store.saveSchedule(newSchedule)
            schedule = newSchedule
            publishPhoneDisplay()
            redrawAll()
        } catch {
            showPreferencesError(error)
        }
    }

    private func refreshPreferences() {
        let oldLogin = store.settings.launchAtLogin
        do {
            try store.refresh()
            applyPreferences()
            if oldLogin != store.settings.launchAtLogin { try reconcileLoginPreference() }
        } catch {
            logFailure("refreshing shared settings", error)
        }
    }

    private func applyPreferences() {
        let updatedSchedule = store.loadSchedule()
        let scheduleChanged = updatedSchedule != schedule
        schedule = updatedSchedule
        #if AIPACEBAR_APP_STORE
        if liveLayout != nil { return }
        #endif
        if let chosenLayout = store.loadLayout(), chosenLayout != layout {
            apply(chosenLayout)
        } else if scheduleChanged {
            publishPhoneDisplay()
            redrawAll()
        }
    }

    private func showPreferencesError(_ error: Error) {
        logFailure("saving shared settings", error)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = language.text("Could not save your settings", "Не удалось сохранить настройки")
        alert.informativeText = language.text("Reopen AIPacebar and try again.",
                                             "Откройте AIPacebar заново и повторите попытку.")
        alert.addButton(withTitle: "OK")
        alert.runModal()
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
                let chosen = store.loadLayout() ?? BarLayout(providers: Set(layout.providers + [.claude]))
                states.removeValue(forKey: .claude)?.cancel()
                apply(chosen)
                if selection == .connectedWithoutSnapshot { warnNoClaudeSnapshot() }
            } catch {
                presentStoreError(error, title: language.text("Could not connect the Claude folder", "Не удалось подключить папку Claude"),
                                  hint: language.text("Try again or choose the AIPacebar folder once more.",
                                                      "Повторите попытку или выберите папку AIPacebar ещё раз."))
            }
        }
    }

    @objc private func selectCursorFolder() {
        do {
            guard try StoreAccess.selectCursorFolder() else { return }
            for provider in layout.providers where provider.isCursor {
                states.removeValue(forKey: provider)?.cancel()
            }
            apply(layout)
        } catch {
            presentStoreError(error, title: language.text("Could not connect the Cursor folder", "Не удалось подключить папку Cursor"),
                              hint: language.text("Choose Cursor’s globalStorage folder that contains state.vscdb.",
                                                  "Выберите папку Cursor globalStorage с файлом state.vscdb."))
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
                let chosen = store.loadLayout() ?? BarLayout(providers: Set(layout.providers + [.codex]))
                states.removeValue(forKey: .codex)?.cancel()
                apply(chosen)
            } catch {
                if !(error is CancellationError), !Task.isCancelled {
                    presentStoreError(error, title: language.text("Could not sign in to Codex", "Не удалось войти в Codex"),
                                      hint: language.text("Try again in a moment.", "Повторите попытку чуть позже."))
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
                    presentStoreError(error, title: language.text("Could not sign out of Codex", "Не удалось выйти из Codex"),
                                      hint: language.text("Try again in a moment.", "Повторите попытку чуть позже."))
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
                chosen = BarLayout(providers: [.claude, .codex])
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

    /// `hint` is shown for system errors, whose own text is raw and may be in another language.
    private func presentStoreError(_ error: Error, title: String, hint: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        switch error {
        case let error as UsageClientError:
            alert.informativeText = error.description(language: language)
        case let error as StoreAccessError:
            alert.informativeText = error.description(language: language)
        default:
            logFailure("store action failed", error)
            alert.informativeText = hint
        }
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    #endif

    private var ownsLoginItem: Bool { Bundle.main.bundleIdentifier == SharedMacSettingsFile.applicationID }

    private var nativeLoginRegistered: Bool {
        guard ownsLoginItem else { return false }
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    private func reconcileLoginPreference() throws {
        guard ownsLoginItem, let desired = store.settings.launchAtLogin else { return }
        if desired, !nativeLoginRegistered {
            try SMAppService.mainApp.register()
        } else if !desired, nativeLoginRegistered {
            try SMAppService.mainApp.unregister()
        }
    }

    @objc private func toggleLoginItem() {
        guard ownsLoginItem else { return }
        let previous = store.settings.launchAtLogin ?? nativeLoginRegistered
        do {
            try store.saveLaunchAtLogin(!previous)
            do {
                try reconcileLoginPreference()
            } catch {
                try? store.saveLaunchAtLogin(previous)
                throw error
            }
        } catch {
            logFailure("login item toggle failed", error)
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
    func fetchLimit() async throws -> LimitWindow {
        let now = Date()
        if provider.isCursor, let month = Calendar.current.dateInterval(of: .month, for: now) {
            return LimitWindow(utilization: provider == .cursorModels ? 42 : 19,
                               resetsAt: month.end, startsAt: month.start)
        }
        return LimitWindow(utilization: provider == .claude ? 67 : 31, resetsAt: now.addingTimeInterval(3 * 24 * 60 * 60))
    }
}
#endif
