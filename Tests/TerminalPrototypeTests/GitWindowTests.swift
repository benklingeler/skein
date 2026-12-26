import AppKit
import Testing
@testable import TerminalPrototype

/// The bar, the menu and the panel of a window that is never on the screen, with a terminal in a repository.
@Suite(.serialized, .takesTurns)
struct GitWindowTests {
    private let sandbox: GitSandbox
    private let store: WorkspaceStore
    private let controller: MainWindowController

    init() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        sandbox = try GitSandbox()
        sandbox.service.settings.projectFolders = [sandbox.path("code")]
        try await sandbox.host("acme/shop")
        try await sandbox.clone(to: "code/shop")
        try sandbox.write("x\n", to: "elsewhere/x.txt")
        store = WorkspaceStore(
            file: sandbox.folder.appending(path: "workspaces.json"),
            services: ShellServices(settings: sandbox.service.settings, git: sandbox.service)
        ) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        store.active.folder = sandbox.path("code/shop")
        store.addTab(in: sandbox.path("code/shop"))
        controller = MainWindowController(store: store)
    }

    private func close() {
        controller.gitPanel.close()
        controller.window?.delegate = nil
        controller.window?.close()
    }

    private func repository() async throws -> GitRepository {
        try await sandbox.wait { controller.gitFocus.repository != nil }
        return try #require(controller.gitFocus.repository)
    }

    /// The title of a menu command, and whether it can be chosen.
    private func state(of action: Selector) -> (title: String, isEnabled: Bool) {
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        let isEnabled = controller.canPerformGit(item) ?? false
        return (item.title, isEnabled)
    }

    @Test func theMenuFollowsTheRepository() async throws {
        defer { close() }
        let shop = try await repository()
        #expect(state(of: #selector(MainWindowController.syncRepository)) == ("Sync", false), "nobody knows yet what comes next")
        await shop.refresh()
        #expect(state(of: #selector(MainWindowController.syncRepository)) == ("Sync", true))
        #expect(state(of: #selector(MainWindowController.openOnHost)) == ("Open on GitLab", true))
        #expect(state(of: #selector(MainWindowController.openRequest)) == ("New Merge Request…", false), "nobody is signed in")
        #expect(state(of: #selector(MainWindowController.showChanges)).isEnabled)
        try sandbox.write("y\n", to: "code/shop/y.txt")
        #expect(await shop.commit("Y").value)
        #expect(state(of: #selector(MainWindowController.syncRepository)) == ("Push 1", true))

        store.addTab(in: sandbox.path("elsewhere"))
        try await sandbox.wait { controller.gitFocus.repository == nil }
        #expect(state(of: #selector(MainWindowController.syncRepository)) == ("Sync", false))
        #expect(state(of: #selector(MainWindowController.openOnHost)) == ("Open on GitHub or GitLab", false))
        #expect(!state(of: #selector(MainWindowController.showChanges)).isEnabled)
        #expect(state(of: #selector(MainWindowController.createRepository)).isEnabled, "also outside of one")
        #expect(controller.canPerformGit(NSMenuItem(title: "", action: #selector(NSWindow.close), keyEquivalent: "")) == nil)
    }

    @Test func theAppIsAskedOnceForWhatItHasOneOf() {
        defer { close() }
        var shown: [String] = []
        sandbox.service.onRepositories = { shown.append("repositories") }
        sandbox.service.onAccounts = { shown.append("accounts") }
        let actions = MainWindowController.barActions { controller }
        actions.openRepositories()
        controller.showRepositories(nil)
        controller.showAccounts(nil)
        #expect(shown == ["repositories", "repositories", "accounts"])
    }

    @Test func allRepositoriesAreFoundBehindAnotherApp() async throws {
        defer { close() }
        let repositories = RepositoriesWindowController(service: sandbox.service) { nil }
        defer { repositories.close() }
        let window = try #require(repositories.window)
        window.alphaValue = 0
        repositories.showWindow(nil)
        #expect(!window.isKeyWindow)
        try await sandbox.wait { sandbox.service.list.repositories.map(\.folder.root) == [sandbox.path("code/shop")] }
    }

    @Test func theMenuKnowsTheRepositoryWithoutTheBar() async throws {
        defer { close() }
        store.services.settings.showsStatusBar = false
        let shop = try await repository()
        controller.gitFocus.isVisible = true
        controller.gitFocus.windowBecameKey()
        try await sandbox.wait { shop.isRead }
        #expect(shop.lastFetch == nil, "nobody asked for a look at the host")
        try sandbox.write("y\n", to: "code/shop/y.txt")
        // As after each command.
        controller.gitFocus.look()
        try await sandbox.wait { shop.status.changes.count == 1 }
    }

    @Test func theBarCanBeHidden() async throws {
        defer { close() }
        #expect(state(of: #selector(MainWindowController.toggleStatusBar)) == ("Hide Status Bar", true))
        let settings = store.services.settings
        let paneArea = PaneAreaView(store: store, onNewPane: {}, onOpenFile: {})
        let area = BarArea(paneArea, bar: GitBar(
            focus: controller.gitFocus, actions: MainWindowController.barActions { nil }
        ), settings: settings)
        area.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        area.layoutSubtreeIfNeeded()
        #expect(paneArea.isAboveBar && paneArea.frame == CGRect(x: 0, y: 28, width: 900, height: 572))
        controller.toggleStatusBar(nil)
        #expect(!settings.showsStatusBar)
        try await sandbox.wait { !paneArea.isAboveBar }
        area.layoutSubtreeIfNeeded()
        #expect(paneArea.frame == area.bounds)
        #expect(state(of: #selector(MainWindowController.toggleStatusBar)) == ("Show Status Bar", true))
    }

    @Test func thePanelOpensGoesOnAndCloses() async throws {
        defer { close() }
        let shop = try await repository()
        let panel = controller.gitPanel
        controller.showChanges(nil)
        #expect(panel.model?.repository === shop && panel.model?.page == .changes)
        #expect(panel.panel?.title == "Git in shop", "for VoiceOver")
        controller.showHistory(nil)
        #expect(panel.model?.page == .history, "the same panel goes to the other page")
        controller.keepInFront(nil)
        #expect(panel.panel?.level == .floating, "the window would cover it")
        controller.keepInFront(nil)
        #expect(panel.panel?.level == .normal)
        controller.showHistory(nil)
        #expect(panel.panel == nil)

        controller.nameNewBranch(in: shop)
        #expect(panel.model?.page == .branches && panel.model?.naming == .commits)
        store.addTab(in: sandbox.path("elsewhere"))
        try await sandbox.wait { panel.panel == nil }
    }

    /// With the keys for closing, someone who writes in a form means the form.
    @Test func theTerminalBehindAFormStaysOpen() throws {
        defer { close() }
        let window = try #require(controller.window)
        #expect(!controller.closes(window))
        #expect(controller.closes(NSWindow()), "such as a form or what opens beside a button")
        #expect(!controller.closes(KeyPanel("Search", over: window) {}))
    }

    /// Presses a key once a button of the window takes it, which it does when it is drawn and can be clicked. Then it
    /// presses again, as an impatient hand does, before anything could happen.
    private func press(_ key: CGKeyCode, _ modifiers: CGEventFlags = [], in window: NSWindow) async throws {
        // SwiftUI does not see the Shift key in an event that AppKit makes.
        let press = try #require(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true))
        press.flags = modifiers
        let event = try #require(NSEvent(cgEvent: press))
        var isTaken = false
        try await sandbox.wait {
            if !isTaken, window.performKeyEquivalent(with: event) {
                isTaken = true
                _ = window.performKeyEquivalent(with: event)
            }
            return isTaken
        }
    }

    private static let enter: CGKeyCode = 36
    private static let escape: CGKeyCode = 53

    @Test func aCommitNeedsNoMouse() async throws {
        defer { close() }
        let shop = try await repository()
        controller.showChanges(nil)
        let panel = try #require(controller.gitPanel.panel)
        for (file, modifiers, ahead) in [("y.txt", CGEventFlags.maskCommand, 1), ("z.txt", [.maskCommand, .maskShift], 0)] {
            try sandbox.write("\(file)\n", to: "code/shop/\(file)")
            await shop.refresh()
            shop.draft = "Add \(file)"
            try await press(Self.enter, modifiers, in: panel)
            try await sandbox.wait { shop.status.changes.isEmpty && !shop.isBusy && shop.status.ahead == ahead }
            #expect(shop.trouble == nil, "the second press finds nothing to commit")
        }
        #expect(shop.notice?.text == "Pushed 2 commits", "the first one stayed here")
        let log = try await sandbox.git("log", "--format=%s", "-2", in: "code/shop")
        #expect(log.split(separator: "\n") == ["Add z.txt", "Add y.txt"])
    }

    @Test func aFormIsAsHighAsWhatItShows() async throws {
        defer { close() }
        let window = try #require(controller.window)
        let creation = RepositoryCreation(.nothing, in: sandbox.path("code"), service: sandbox.service)
        creation.name = "new"
        Sheet.open(over: window) { CreateRepositoryView(creation: creation, finish: { _ in }, close: $0) }
        let sheet = try #require(window.attachedSheet)
        try await sandbox.wait { creation.canRun }
        try await Task.sleep(for: .milliseconds(300))
        let form = sheet.frame.height
        #expect(form > 250)

        // Nothing can be made in there, so the steps stay with what went wrong.
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: sandbox.path("code"))
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sandbox.path("code")) }
        try await press(Self.enter, in: sheet)
        try await sandbox.wait { creation.failure != nil && sheet.frame.height < form - 50 }
        creation.goBack()
        try await sandbox.wait { sheet.frame.height == form }
        try await press(Self.escape, in: sheet)
        try await sandbox.wait { window.attachedSheet == nil }
    }

    @Test func aRepositoryOpensInItsWorkspace() {
        defer { close() }
        let shop = store.active
        store.addWorkspace(folder: sandbox.path("elsewhere"))
        let count = store.workspaces.count
        controller.goToWorkspace(in: sandbox.path("Code/SHOP"))
        #expect(store.workspaces.count == count && store.active === shop, "it has one already")
        controller.goToWorkspace(in: sandbox.path("hosts"))
        #expect(store.workspaces.count == count + 1 && store.active.folder == sandbox.path("hosts"))
    }

    @Test func repositoriesAreFoundInTheSearch() async throws {
        defer { close() }
        await sandbox.service.list.update()
        var opened: [String] = []
        let search = QuickSearch.repositories(sandbox.service.list, open: { opened.append($0) }, clone: { opened.append("clone") })
        #expect(search.results.map(\.title) == ["shop", "Clone Repository…"])
        #expect(search.results[0].mark?.kind == .gitlab && search.results[0].note.hasSuffix("/code"))
        search.text = "nothing like it"
        #expect(search.results.map(\.title) == ["Clone Repository…"], "maybe it is not here yet")
        search.text = "code sh"
        for result in search.results {
            if case let .finish(act) = result.choose() { act() }
        }
        #expect(opened == [sandbox.path("code/shop"), "clone"])
    }

    @Test func theSettingsOpenAtAPage() {
        defer { close() }
        let settings = SettingsWindowController(
            services: store.services, shortcuts: MenuShortcuts(menu: NSMenu(), settings: store.services.settings)
        )
        settings.open(.git)
        #expect(settings.window?.title == "Git")
        settings.open(.snippets)
        #expect(settings.window?.title == "Snippets")
    }
}
