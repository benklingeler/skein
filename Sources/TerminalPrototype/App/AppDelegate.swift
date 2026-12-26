import AppKit
import SkeinLink

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var integration: AgentIntegration?
    private var windows: AppWindows?
    private var notifier: AttentionNotifier?
    private lazy var passwordWatch = PasswordWatch { [weak self] in self?.windows?.stores ?? [] }
    private var shortcuts: MenuShortcuts?
    private var settingsController: SettingsWindowController?
    private var repositoriesController: RepositoriesWindowController?
    private lazy var secureKeyboard = SecureKeyboard { [weak self] in
        guard let controller = self?.windows?.current, controller.window?.isKeyWindow == true else { return false }
        return controller.store.active.focusedPane?.session.asksForPassword == true
    }
    private lazy var hotkey = GlobalHotkey { [weak self] in self?.windows?.current?.toggleApp() }
    private let openedItems = OpenedItems()

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.servicesProvider = openedItems
        // Text goes from a terminal to the services of other apps, and back.
        NSApp.registerServicesMenuSendTypes([.string], returnTypes: [.string])
        Task { await start() }
    }

    func application(_: NSApplication, open urls: [URL]) {
        openedItems.open(urls)
    }

    func applicationDockMenu(_: NSApplication) -> NSMenu? {
        windows.map { DockMenu.make(for: $0) }
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard mayQuit() else { return .terminateCancel }
        windows?.willQuit()
        return .terminateNow
    }

    private func mayQuit() -> Bool {
        let work = RunningWork(in: windows?.panes ?? [])
        guard !work.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "Quit Skein?"
        alert.informativeText = work.quitText
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func applicationWillTerminate(_: Notification) {
        windows?.saveForQuit()
        integration?.stop()
    }

    @objc func openPage(_ sender: NSMenuItem) {
        if let page = sender.representedObject as? URL { NSWorkspace.shared.open(page) }
    }

    @objc func showSettings(_: Any?) {
        let services = windows?.services
        showSettings(services?.snippets.draft != nil ? .snippets : services?.layouts.draft != nil ? .layouts : nil)
    }

    private func showSettings(_ page: SettingsWindowController.Page?) {
        guard let services = windows?.services, let shortcuts else { return }
        let controller = settingsController ?? SettingsWindowController(services: services, shortcuts: shortcuts)
        settingsController = controller
        if let page { controller.open(page) }
        showWindow(of: controller)
    }

    private func showRepositories() {
        guard let services = windows?.services else { return }
        let controller = repositoriesController ?? RepositoriesWindowController(service: services.git) { [weak self] in
            self?.windows?.current
        }
        repositoriesController = controller
        showWindow(of: controller)
    }

    private func showWindow(of controller: NSWindowController) {
        // Else a window that is kept in front would hide it.
        if let level = windows?.current?.window?.level { controller.window?.level = level }
        controller.showWindow(nil)
    }

    private static let folder = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? Connection.bundleIdentifier)

    /// False if the app cannot start now, because one with the earlier ID still uses the workspaces.
    private func takeOverEarlierData() -> Bool {
        guard Bundle.main.bundleIdentifier == Connection.bundleIdentifier, EarlierData.exists() else { return true }
        let alert = NSAlert()
        guard NSRunningApplication.runningApplications(withBundleIdentifier: EarlierData.bundleIdentifier).isEmpty else {
            alert.messageText = "An earlier version of Skein is still running"
            alert.informativeText = "Quit it, then open this one again. It takes over your workspaces."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return false
        }
        do {
            try EarlierData.move()
            EarlierData.copySettings()
            return true
        } catch {
            alert.messageText = "Your workspaces could not be taken over from the earlier version"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "Quit")
            alert.runModal()
            return false
        }
    }

    private func start() async {
        guard takeOverEarlierData() else { return NSApp.terminate(nil) }
        let settings = AppSettings(defaults: .standard)
        settings.appStarted(isNew: !AppWindows.areSaved(in: Self.folder))
        observe(settings) { NSApp.appearance = settings.appearance.appearance }
        observe(settings) { TerminalEngine.shared.apply(settings) }
        observe(settings) { [secureKeyboard] in secureKeyboard.isWanted = settings.securesKeyboard }
        let integration = await startIntegration()
        self.integration = integration
        observe(settings) { integration?.apply(settings) }
        let services = ShellServices(settings: settings, history: CommandHistory(
            file: Self.folder.appending(path: "commands.jsonl"), isSaving: settings.keepsHistory
        ), snippets: SnippetStore(file: Self.folder.appending(path: "snippets.json")),
        layouts: LayoutStore(file: Self.folder.appending(path: "layouts.json")),
        output: SavedOutput(in: Self.folder), git: makeGit(settings))
        observe(settings) { services.history.isSaving = settings.keepsHistory }
        let windows = AppWindows(folder: Self.folder, services: services) { pane, directory, start in
            TerminalSession(
                directory: directory, environment: integration?.environment(for: pane, start: start) ?? [:],
                command: integration?.command
            )
        }
        self.windows = windows
        windows.onOpen = { [weak self] in self?.connectNotifier(to: $0) }
        windows.restore()
        guard let controller = windows.current else { return }
        let menu = MainMenu.make(appName: "Skein", controller: controller)
        NSApp.mainMenu = menu
        let shortcuts = MenuShortcuts(menu: menu, settings: settings)
        self.shortcuts = shortcuts
        observe(settings) { shortcuts.apply() }
        observe(settings) { [hotkey] in hotkey.keys = settings.hotkey.flatMap { Hotkey($0) } }
        windows.onChange = { [openedItems] controller in
            MainMenu.retarget(menu, to: controller)
            openedItems.store = controller.store
        }
        startNotifier(for: windows)
        passwordWatch.check()
        windows.show()
        NSApp.activate()
        openedItems.store = controller.store
        do {
            try integration?.acceptCommands()
        } catch {
            NSLog("The sk command cannot reach the app: %@", error.localizedDescription)
        }
        for controller in windows.controllers {
            if let damage = controller.store.damage, let window = controller.window { show(damage, in: window) }
        }
        if let window = controller.window { LevelQuestion.ask(settings, in: window) }
    }

    private func makeGit(_ settings: AppSettings) -> GitService {
        weak var service: GitService?
        let accounts = AccountStore(
            file: Self.folder.appending(path: "accounts.json"), vault: Keychain(),
            tools: { service?.tools ?? AccountTools(path: "", environment: [:]) }
        )
        let git = GitService(settings: settings, accounts: accounts) { SSHConfig.load() }
        service = git
        git.openPage = { NSWorkspace.shared.open($0) }
        git.onAccounts = { [weak self] in self?.showSettings(.git) }
        git.onRepositories = { [weak self] in self?.showRepositories() }
        git.onNewBranch = { [weak self] in self?.windows?.current?.nameNewBranch(in: $0) }
        return git
    }

    /// Applies settings now and again whenever one that it read changes.
    private func observe(_ settings: AppSettings, _ apply: @escaping @MainActor @Sendable () -> Void) {
        withObservationTracking(apply) { [weak self] in
            Task { @MainActor in self?.observe(settings, apply) }
        }
    }

    /// Without a bundle, as with "swift run", macOS has no notifications for the app.
    private func startNotifier(for windows: AppWindows) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let notices = SystemNotices { [weak windows] id in
            for store in windows?.stores ?? [] {
                if let pane = store.panes.first(where: { $0.id == id }) { store.show(pane) }
            }
            NSApp.activate()
        }
        notifier = AttentionNotifier(stores: { [weak windows] in windows?.stores ?? [] }, presenter: notices)
    }

    private func connectNotifier(to controller: MainWindowController) {
        let store = controller.store
        store.onNotification = { [weak self] in self?.notifier?.programNotified($0, title: $1, body: $2) }
        store.onNotify = { [weak self] in self?.notifier?.notified($0, text: $1) }
        store.onCommandEnd = { [weak self] in self?.notifier?.commandEnded($0, $1) }
        store.onBell = { [weak self] in self?.notifier?.bellRang() }
        controller.onActive = { [weak self] in self?.notifier?.windowBecameActive() }
    }

    private func show(_ damage: WorkspaceStore.Damage, in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = "Your workspaces could not be read"
        switch damage {
        case let .movedAside(copy):
            alert.informativeText = "Skein starts with new ones. The old file is kept as “\(copy.lastPathComponent)”."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Show in Finder")
            alert.beginSheetModal(for: window) { response in
                if response == .alertSecondButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([copy]) }
            }
        case .notSaving:
            alert.informativeText = "The old file could not be moved, so Skein leaves it alone "
                + "and does not save workspaces until the next start."
            alert.beginSheetModal(for: window)
        }
    }

    /// What "sk install" added to other programs reads from here, so it follows the app that runs.
    private func updateInstallation() {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", let identifier = Bundle.main.bundleIdentifier else { return }
        do {
            try AppLink.point(to: app, in: Self.folder)
            // A test app has no part in the settings of other programs.
            guard identifier == Connection.bundleIdentifier else { return }
            try Installer(app: app, folder: Self.folder).refresh()
        } catch {
            NSLog("What sk install added could not be updated: %@", "\(error)")
        }
    }

    /// The terminals work without the integration; only the status of the agents is missing then.
    private func startIntegration() async -> AgentIntegration? {
        updateInstallation()
        do {
            let integration = try AgentIntegration(folder: Self.folder) { [weak self] request in
                self?.windows?.current?.store.open(request)
            } message: { [weak self] pane, message in
                self?.windows?.stores.forEach { $0.received(message, for: pane) }
            } shell: { [weak self] pane, message in
                // Only the window with the terminal has an answer.
                self?.windows?.stores.map { $0.received(message, for: pane) }.joined() ?? ""
            } handler: { [weak self] pane, event in
                self?.windows?.stores.forEach { $0.received(event, for: pane) }
            }
            try await integration.start()
            return integration
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "The status of Claude and other agents is not available"
            alert.runModal()
            return nil
        }
    }
}
