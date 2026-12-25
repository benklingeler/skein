import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var integration: AgentIntegration?
    private var store: WorkspaceStore?
    private var windowController: MainWindowController?

    func applicationDidFinishLaunching(_: Notification) {
        Task { await start() }
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        let busy = store?.workspaces.flatMap(\.panes).count { $0.agent?.isBusy == true } ?? 0
        guard busy > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit and stop Claude?"
        alert.informativeText = busy == 1
            ? "1 Claude session is still working."
            : "\(busy) Claude sessions are still working."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_: Notification) {
        integration?.stop()
    }

    private func start() async {
        let integration = await startIntegration()
        self.integration = integration
        let store = WorkspaceStore { pane, directory in
            TerminalSession(directory: directory, environment: integration?.environment(for: pane) ?? [:])
        }
        self.store = store
        let controller = MainWindowController(store: store)
        windowController = controller
        NSApp.mainMenu = MainMenu.make(appName: "Terminal Prototype", controller: controller)
        store.open(store.workspaces[0])
        controller.showWindow(nil)
        NSApp.activate()
    }

    /// The terminals work without the integration; only the Claude status is missing then.
    private func startIntegration() async -> AgentIntegration? {
        do {
            let folder = try FileManager.default
                .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appending(path: Bundle.main.bundleIdentifier ?? "dev.local.terminal-prototype")
            let integration = try AgentIntegration(folder: folder) { [weak self] pane, event in
                self?.store?.received(event, for: pane)
            }
            try await integration.start()
            return integration
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Claude status is not available"
            alert.runModal()
            return nil
        }
    }
}
