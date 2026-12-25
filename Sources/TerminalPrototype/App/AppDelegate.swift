import AppKit
import SkeinLink

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var integration: AgentIntegration?
    private var store: WorkspaceStore?
    private var windowController: MainWindowController?
    private var notifier: AttentionNotifier?

    func applicationDidFinishLaunching(_: Notification) {
        Task { await start() }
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

    private static let folder = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "dev.local.terminal-prototype")

    private func start() async {
        let integration = await startIntegration()
        self.integration = integration
        let store = WorkspaceStore(file: Self.folder.appending(path: "workspaces.json")) { pane, directory, start in
            TerminalSession(directory: directory, environment: integration?.environment(for: pane, start: start) ?? [:])
        }
        self.store = store
        let controller = MainWindowController(store: store)
        windowController = controller
        NSApp.mainMenu = MainMenu.make(appName: "Skein", controller: controller)
        store.open(store.active)
        startNotifier(store: store, controller: controller)
        controller.showWindow(nil)
        NSApp.activate()
        do {
            try integration?.acceptCommands()
        } catch {
            NSLog("The sk command cannot reach the app: %@", error.localizedDescription)
        }
        if let damage = store.damage, let window = controller.window { show(damage, in: window) }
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
