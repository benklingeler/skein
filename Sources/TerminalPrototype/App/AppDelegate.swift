import AppKit
import SkeinLink

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var integration: AgentIntegration?
    private var store: WorkspaceStore?
    private var windowController: MainWindowController?
    private var notifier: AttentionNotifier?
    private var shortcuts: MenuShortcuts?
    private var settingsController: SettingsWindowController?
    private lazy var secureKeyboard = SecureKeyboard()
    private lazy var hotkey = GlobalHotkey { [weak self] in self?.windowController?.toggleApp() }
    private let openedItems = OpenedItems()

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.servicesProvider = openedItems
        Task { await start() }
    }

    func application(_: NSApplication, open urls: [URL]) {
        openedItems.open(urls)
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        let work = RunningWork(in: store?.panes ?? [])
        guard !work.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Skein?"
        alert.informativeText = work.quitText
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_: Notification) {
        store?.saveForQuit()
        integration?.stop()
    }

    @objc func openPage(_ sender: NSMenuItem) {
        if let page = sender.representedObject as? URL { NSWorkspace.shared.open(page) }
    }

    @objc func showSettings(_: Any?) {
        guard let store, let shortcuts else { return }
        let controller = settingsController ?? SettingsWindowController(services: store.services, shortcuts: shortcuts)
        settingsController = controller
        if store.services.snippets.draft != nil { controller.showSnippets() }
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
        let workspaces = Self.folder.appending(path: "workspaces.json")
        settings.appStarted(isNew: !FileManager.default.fileExists(atPath: workspaces.path(percentEncoded: false)))
        observe(settings) { NSApp.appearance = settings.appearance.appearance }
        observe(settings) { TerminalEngine.shared.apply(settings) }
        observe(settings) { [secureKeyboard] in secureKeyboard.isWanted = settings.securesKeyboard }
        let integration = await startIntegration()
        self.integration = integration
        observe(settings) { integration?.apply(settings) }
        let services = ShellServices(settings: settings, history: CommandHistory(
            file: Self.folder.appending(path: "commands.jsonl"), isSaving: settings.keepsHistory
        ), snippets: SnippetStore(file: Self.folder.appending(path: "snippets.json")),
        output: SavedOutput(in: Self.folder))
        observe(settings) { services.history.isSaving = settings.keepsHistory }
        let store = WorkspaceStore(file: workspaces, services: services) { pane, directory, start in
            TerminalSession(
                directory: directory, environment: integration?.environment(for: pane, start: start) ?? [:],
                command: integration?.command
            )
        }
        self.store = store
        let controller = MainWindowController(store: store)
        windowController = controller
        let menu = MainMenu.make(appName: "Skein", controller: controller)
        NSApp.mainMenu = menu
        let shortcuts = MenuShortcuts(menu: menu, settings: settings)
        self.shortcuts = shortcuts
        observe(settings) { shortcuts.apply() }
        observe(settings) { [hotkey] in hotkey.keys = settings.hotkey.flatMap { Hotkey($0) } }
        store.open(store.active)
        startNotifier(store: store, controller: controller)
        controller.showWindow(nil)
        NSApp.activate()
        openedItems.store = store
        do {
            try integration?.acceptCommands()
        } catch {
            NSLog("The sk command cannot reach the app: %@", error.localizedDescription)
        }
        guard let window = controller.window else { return }
        if let damage = store.damage { show(damage, in: window) }
        LevelQuestion.ask(settings, in: window)
    }

    /// Applies settings now and again whenever one that it read changes.
    private func observe(_ settings: AppSettings, _ apply: @escaping @MainActor @Sendable () -> Void) {
        withObservationTracking(apply) { [weak self] in
            Task { @MainActor in self?.observe(settings, apply) }
        }
    }

    /// Without a bundle, as with "swift run", macOS has no notifications for the app.
    private func startNotifier(store: WorkspaceStore, controller: MainWindowController) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let notices = SystemNotices { [weak store, weak controller] id in
            guard let store, let pane = store.panes.first(where: { $0.id == id }) else { return }
            store.focus(pane)
            controller?.window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
        let notifier = AttentionNotifier(store: store, presenter: notices)
        self.notifier = notifier
        store.onNotification = { [weak notifier] in notifier?.programNotified($0, title: $1, body: $2) }
        store.onNotify = { [weak notifier] in notifier?.notified($0, text: $1) }
        store.onCommandEnd = { [weak notifier] in notifier?.commandEnded($0, $1) }
        store.onBell = { [weak notifier] in notifier?.bellRang() }
        controller.onActive = { [weak notifier] in notifier?.windowBecameActive() }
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
                self?.store?.open(request)
            } message: { [weak self] pane, message in
                self?.store?.received(message, for: pane)
            } shell: { [weak self] pane, message in
                self?.store?.received(message, for: pane)
            } handler: { [weak self] pane, event in
                self?.store?.received(event, for: pane)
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
