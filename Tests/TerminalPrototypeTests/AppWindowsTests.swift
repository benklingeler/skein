import AppKit
import Testing
@testable import TerminalPrototype

/// Several windows with workspaces of their own. None of them is ever on screen here.
@Suite(.serialized)
final class AppWindowsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-windows-\(UUID().uuidString)")
    private let suite = "windows-\(UUID().uuidString)"

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func makeWindows() throws -> AppWindows {
        NSApplication.shared.setActivationPolicy(.accessory)
        _ = folder.appending(path: "workspaces.json").withTwoWorkspaces
        let windows = AppWindows(
            folder: folder, services: ShellServices(output: SavedOutput(in: folder)),
            defaults: try #require(UserDefaults(suiteName: suite))
        ) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        windows.restore()
        return windows
    }

    /// The windows of a test that is over, without asking for a quit.
    private func close(_ windows: AppWindows) {
        for window in windows.controllers.compactMap(\.window) {
            window.delegate = nil
            window.close()
        }
    }

    @Test func aNewWindowHasAWorkspaceInTheSameFolder() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        first.store.addWorkspace(folder: "/usr/bin")

        first.newWindow(nil)
        let second = try #require(windows.current)
        #expect(second !== first)
        #expect(windows.controllers.count == 2)
        #expect(second.store.workspaces.map(\.folder) == ["/usr/bin"])
        #expect(second.store.workspaces[0].name == "Bin")
        #expect(second.store.panes.count == 1)
        #expect(second.store.services === first.store.services)
    }

    @Test func windowsComeBackAfterARestart() throws {
        let windows = try makeWindows()
        let first = try #require(windows.current)
        first.newWindow(nil)
        first.newWindow(nil)
        windows.makeCurrent(windows.controllers[1])
        let panes = windows.stores.map { $0.panes.map(\.id) }
        #expect(Set(panes.joined()).count == 3)
        windows.saveForQuit()
        // As macOS does while the app quits.
        windows.controllers.forEach { $0.window?.close() }

        #expect(AppWindows.areSaved(in: folder))
        let again = try makeWindows()
        defer { close(again) }
        #expect(again.stores.map { $0.panes.map(\.id) } == panes)
        #expect(again.current === again.controllers[1])
    }

    @Test func aWorkspaceMovesWithItsRunningTerminals() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        let workspace = first.store.workspaces[1]
        first.store.open(workspace)
        let pane = try #require(workspace.panes.first)

        first.moveWorkspaceToNewWindow(nil)
        let second = try #require(windows.current)
        #expect(first.store.workspaces.count == 1)
        #expect(second.store.workspaces.first === workspace)
        #expect(second.store.panes.first === pane)
        // What the terminal reports arrives in the new window.
        second.store.addTab()
        pane.session.onFocus?()
        #expect(second.store.active.focusedPaneID == pane.id)
        #expect(first.store.closed.last == nil)

        // The last workspace stays in its window.
        first.moveWorkspaceToNewWindow(nil)
        #expect(windows.controllers.count == 2)
    }

    @Test func theLastWorkspaceThatMovesAwayClosesItsWindow() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        first.newWindow(nil)
        let second = try #require(windows.current)
        let workspace = second.store.active
        let pane = try #require(workspace.panes.first)
        #expect(second.store.otherWindows?().first === first.store)

        second.store.moveToWindow?(workspace, first.store)
        #expect(windows.controllers.count == 1)
        #expect(windows.current === first)
        #expect(first.store.workspaces.last === workspace)
        #expect(first.store.active === workspace)
        #expect(first.store.active.panes.first === pane)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "windows").path).isEmpty)
        // It moved, so there is nothing to open again.
        #expect(first.store.closed.last == nil)
        first.store.addTab()
        pane.session.onFocus?()
        #expect(first.store.active.focusedPaneID == pane.id)
    }

    @Test func aClosedWindowEndsItsTerminalsAndItsWorkspacesCanComeBack() async throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        first.newWindow(nil)
        weak var closing = windows.current
        weak var pane = closing?.store.panes.first
        let id = try #require(pane?.id)
        #expect(pane != nil)

        autoreleasepool { closing?.window?.close() }
        #expect(windows.controllers.count == 1)
        #expect(windows.current === first)
        let end = ContinuousClock.now + patience
        while pane != nil || closing != nil, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        #expect(pane == nil, "The shell would go on without a window.")
        #expect(closing == nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "windows").path)
        #expect(files.isEmpty)

        first.store.reopen()
        #expect(first.store.workspaces.count == 3)
        #expect(first.store.active.panes.map(\.id) == [id])
    }

    @Test func theMenusWorkInTheWindowInFront() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        let menu = MainMenu.make(appName: "Skein", controller: first)
        windows.onChange = { MainMenu.retarget(menu, to: $0) }
        let split = try #require(menu.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == "Split Right" })
        #expect(split.target === first)

        first.newWindow(nil)
        #expect(split.target === windows.current)
        #expect(split.target !== first)
        windows.current?.window?.close()
        #expect(split.target === first)
    }

    @Test func theMenuMovesAWorkspaceToAnotherWindow() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        let menu = MainMenu.make(appName: "Skein", controller: first)
        windows.onChange = { MainMenu.retarget(menu, to: $0) }
        let others = try #require(menu.items.compactMap(\.submenu).flatMap(\.items).first {
            $0.title == "Move Workspace to Window"
        }?.submenu)
        // As macOS does before it opens the menu.
        func open(_ menu: NSMenu) {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
        }
        open(others)
        #expect(others.items.map(\.title) == ["No Other Window"])
        #expect(others.items.allSatisfy { !$0.isEnabled })

        first.newWindow(nil)
        first.store.addWorkspace(folder: "/usr/bin")
        windows.makeCurrent(first)
        let (workspace, second) = (first.store.active, windows.controllers[1])
        open(others)
        #expect(others.items.map(\.title) == [second.store.active.name])
        #expect(others.items.allSatisfy { $0.isEnabled })
        others.performActionForItem(at: 0)
        #expect(second.store.active === workspace)
        #expect(!first.store.workspaces.contains { $0 === workspace })
        #expect(windows.current === second)
    }

    /// A window that comes to the front asks its terminal with the keyboard to report that. An old one would open its
    /// own workspace again.
    @Test func theTerminalThatOpensHasTheKeyboardWhenItsWindowComesForward() async throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        first.newWindow(nil)
        let second = try #require(windows.current)
        for window in windows.controllers.compactMap(\.window) {
            (window.alphaValue, window.ignoresMouseEvents) = (0, true)
        }
        windows.show()
        try await Task.sleep(for: .milliseconds(200))
        let old = second.store.active
        let (moved, pane) = (first.store.active, try #require(first.store.active.focusedPane))
        #expect(second.window?.firstResponder === old.focusedPane?.session.view)

        windows.move(moved, from: first.store, to: second.store)
        #expect(second.window?.firstResponder === pane.session.view)
        try await Task.sleep(for: .milliseconds(200))
        #expect(second.store.active === moved)

        windows.makeCurrent(first)
        first.window?.makeKeyAndOrderFront(nil)
        let waiting = try #require(old.focusedPane)
        second.store.show(waiting)
        #expect(second.window?.firstResponder === waiting.session.view)
        try await Task.sleep(for: .milliseconds(200))
        #expect(second.store.active === old)
    }

    @Test func aWindowStaysInFrontWithItsPanels() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let controller = try #require(windows.current)
        let window = try #require(controller.window)
        let item = NSMenuItem(title: "", action: #selector(MainWindowController.keepInFront), keyEquivalent: "")
        controller.keepInFront(nil)
        #expect(controller.validateMenuItem(item) && item.state == .on)
        #expect(window.level == .floating)
        controller.searchHistory(nil)
        #expect(controller.quickSearch.panel?.level == .floating)
        controller.quickSearch.close()
        controller.keepInFront(nil)
        #expect(controller.validateMenuItem(item) && item.state == .off)
        #expect(window.level == .normal)
    }

    @Test func theDockOffersTheTerminalsThatWait() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        first.newWindow(nil)
        let second = try #require(windows.current)
        #expect(DockMenu.make(for: windows).items.map(\.title) == ["New Tab", "New Workspace", "New Window"])

        first.store.addTab()
        let pane = first.store.panes[0]
        pane.rename(to: "Shop")
        pane.received(HookEvent(name: "PermissionRequest", sessionID: "s", toolName: "Bash"), isWatched: false)
        var activations = 0
        let menu = DockMenu.make(for: windows) { activations += 1 }
        let status = try #require(pane.statusText())
        #expect(menu.items.map(\.title) == ["Shop: \(status)", "", "New Tab", "New Workspace", "New Window"])
        menu.performActionForItem(at: 0)
        #expect(first.store.active.focusedPaneID == pane.id)

        let count = second.store.panes.count
        windows.makeCurrent(second)
        menu.performActionForItem(at: 2)
        #expect(second.store.panes.count == count + 1)
        menu.performActionForItem(at: 4)
        #expect(windows.controllers.count == 3)
        #expect(activations == 3)
    }

    @Test func theNextWaitingTerminalCanBeInAnotherWindow() throws {
        let windows = try makeWindows()
        defer { close(windows) }
        let first = try #require(windows.current)
        first.newWindow(nil)
        let second = try #require(windows.current)
        first.store.addTab()
        let (own, foreign) = (first.store.panes[0], second.store.panes[0])
        #expect(windows.nextWaiting(from: first.store) == nil)

        for pane in [own, foreign] {
            pane.received(HookEvent(name: "PermissionRequest", sessionID: "s", toolName: "Bash"), isWatched: false)
        }
        #expect(windows.nextWaiting(from: first.store)?.pane === foreign)
        #expect(windows.nextWaiting(from: second.store)?.pane === own)
    }
}
