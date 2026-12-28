import AppKit
import Testing
@testable import TerminalPrototype

/// No shell runs here: the sessions never enter a window.
struct WorkspaceStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-store-\(UUID().uuidString)")
    private var file: URL { folder.appending(path: "workspaces.json") }

    private func makeStore(starts: ((StartCommand?) -> Void)? = nil) -> WorkspaceStore {
        WorkspaceStore(file: file.withTwoWorkspaces) { _, directory, start in
            starts?(start)
            return TerminalSession(directory: directory, environment: [:])
        }
    }

    private func event(_ name: HookEvent.Name, session: UUID, source: String? = nil) -> HookEvent {
        HookEvent(name: name.rawValue, sessionID: session.uuidString.lowercased(), source: source)
    }

    @Test func aNewTabFillsTheWindowAndASplitSharesIt() {
        let store = makeStore()
        store.open(store.active)
        store.addTab()
        #expect(store.active.tabs.count == 2)
        #expect(store.active.tree?.paneIDs.count == 1)
        store.split(.sideBySide)
        #expect(store.active.tabs.count == 2)
        #expect(store.active.tree?.paneIDs.count == 2)
        #expect(store.panes.count == 3)
        #expect(store.active.panesByTab.map(\.count) == [1, 2])
        #expect(store.active.panesByTab.flatMap { $0 }.map(\.id) == store.panes.map(\.id))
    }

    @Test func closingTheLastPaneOfATabShowsTheNeighbor() throws {
        let store = makeStore()
        store.open(store.active)
        store.addTab()
        store.addTab()
        let panes = store.panes
        store.focus(panes[1])
        store.active.remove(panes[1].id)
        #expect(store.active.focusedPaneID == panes[2].id)
        store.active.remove(panes[0].id)
        #expect(store.active.focusedPaneID == panes[2].id)
        store.active.remove(panes[2].id)
        #expect(store.active.selectedTab == nil)
        store.open(store.active)
        #expect(store.panes.count == 1)
    }

    @Test func aRestartKeepsTabsFoldersAndClaudeSessions() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = UUID()
        let store = makeStore()
        store.open(store.active)
        store.panes[0].directoryChanged(to: "/usr/share")
        store.addTab()
        store.split(.stacked)
        let claude = try #require(store.active.focusedPane)
        claude.received(event(.userPromptSubmit, session: session), isWatched: true)
        claude.titleChanged(to: "✳ Fix the login page")
        store.rename(store.workspaces[1], to: "Second")
        let tabs = store.active.tabs
        store.saveForQuit()
        claude.received(event(.sessionEnd, session: session), isWatched: true)

        var starts: [StartCommand?] = []
        let restarted = makeStore { starts.append($0) }
        #expect(restarted.active.tabs == tabs)
        #expect(restarted.workspaces[1].name == "Second")
        #expect(restarted.panes[0].directory == "/usr/share")
        #expect(starts == [nil, nil, .resume(AgentSession(agent: .claude, id: session))])
        let restored = try #require(restarted.active.focusedPane)
        #expect(restored.title == "Fix the login page")
        #expect(restored.isPaused)
        restored.started()
        #expect(!restored.isPaused)
    }

    @Test func anUnreadableFileIsKeptUnderANewName() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = Data("{\"workspaces\":[{\"name\":\"Client\"".utf8)
        try old.write(to: file)
        let store = makeStore()
        guard case let .movedAside(copy) = store.damage else {
            Issue.record("\(String(describing: store.damage))")
            return
        }
        #expect(try Data(contentsOf: copy) == old)
        #expect(store.workspaces.count == 1)
        store.rename(store.workspaces[0], to: "New")
        store.saveForQuit()
        #expect(makeStore().workspaces[0].name == "New")
        #expect(makeStore().damage == nil)
    }

    @Test func anUnreadableFileThatCannotMoveIsNotOverwritten() throws {
        let path = folder.path(percentEncoded: false)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = Data("not json".utf8)
        try old.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        let store = makeStore()
        #expect(store.damage == .notSaving)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        store.rename(store.workspaces[0], to: "New")
        store.saveForQuit()
        #expect(try Data(contentsOf: file) == old)
    }

    @Test func aFirstStartHasOneWorkspaceAndIsNoDamage() {
        let store = WorkspaceStore(file: file) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        #expect(store.damage == nil)
        #expect(store.workspaces.map(\.name) == ["Home"])
        #expect(!store.workspaces[0].hasOwnName)
        #expect(store.workspaces[0].folder.abbreviatingHome == "~")
    }

    @Test func theNextWaitingTerminalComesAfterTheFocusedOne() throws {
        let store = makeStore()
        store.open(store.active)
        store.addTab()
        store.open(store.workspaces[1])
        store.focus(store.panes[0])
        let panes = store.panes
        #expect(store.nextWaiting()?.pane == nil)
        for index in [0, 1, 2] {
            panes[index].received(HookEvent(name: "PermissionRequest", sessionID: "s", toolName: "Bash"), isWatched: false)
        }
        #expect(store.nextWaiting()?.pane === panes[1])
        store.focus(panes[1])
        #expect(store.nextWaiting()?.pane === panes[2])
        store.focus(panes[2])
        #expect(store.nextWaiting()?.pane === panes[0])
        panes[0].received(HookEvent(name: "Stop", sessionID: "s"), isWatched: true)
        #expect(store.nextWaiting()?.pane === panes[1])
    }

    @Test func onlySessionsWithAPromptAreContinued() throws {
        let store = makeStore()
        store.open(store.active)
        let pane = store.panes[0]
        let session = UUID()
        pane.received(event(.sessionStart, session: session, source: "startup"), isWatched: true)
        #expect(pane.resumable == nil)
        pane.received(event(.userPromptSubmit, session: session), isWatched: true)
        #expect(pane.resumable?.id == session)
        pane.received(event(.sessionStart, session: session, source: "compact"), isWatched: true)
        #expect(pane.resumable?.id == session)
        pane.commandFinished()
        #expect(pane.resumable == nil)
        pane.received(HookEvent(name: "Stop", sessionID: "x; rm file"), isWatched: true)
        #expect(pane.resumable == nil)
    }

    @Test func theMenuShortcutsReachTabsAndTerminals() throws {
        let store = makeStore()
        let controller = MainWindowController(store: store)
        let menu = MainMenu.make(appName: "Test", controller: controller)
        store.open(store.active)

        // Built like the events of a real keyboard with the current layout, but handed only to this menu.
        func press(_ keyCode: CGKeyCode, _ modifiers: CGEventFlags = .maskCommand) throws -> Bool {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true))
            event.flags = modifiers
            return menu.performKeyEquivalent(with: try #require(NSEvent(cgEvent: event)))
        }
        func focused() -> Int? { store.panes.firstIndex { $0.id == store.active.focusedPaneID } }
        let one: CGKeyCode = 18, two: CGKeyCode = 19, t: CGKeyCode = 17, w: CGKeyCode = 13, tab: CGKeyCode = 48

        #expect(try press(t))
        #expect(try press(t))
        #expect(store.active.tabs.count == 3)
        #expect(try press(one))
        #expect(focused() == 0)
        #expect(try press(tab, .maskControl))
        #expect(focused() == 1)
        #expect(try press(tab, [.maskControl, .maskShift]))
        #expect(focused() == 0)
        #expect(try press(tab, [.maskControl, .maskShift]))
        #expect(focused() == 2)
        #expect(try press(two, [.maskCommand, .maskAlternate]))
        #expect(store.active === store.workspaces[1])
        #expect(focused() == 3)
        #expect(try press(two))
        #expect(store.active === store.workspaces[0])
        #expect(focused() == 1)
        #expect(try press(w))
        #expect(store.panes.count == 3)
    }

    @Test func filePathsAreFound() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "src")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let file = source.appending(path: "über uns.md")
        try Data("text".utf8).write(to: file)
        let directory = folder.path(percentEncoded: false)
        let path = file.standardizedFileURL.path(percentEncoded: false)

        #expect(FileReference("src/über uns.md", in: directory) == FileReference(path: path))
        #expect(FileReference("./src/über uns.md:12", in: directory) == FileReference(path: path, line: 12))
        #expect(FileReference("\(path):12:5", in: "/") == FileReference(path: path, line: 12))
        #expect(FileReference(file.absoluteString, in: "/") == FileReference(path: path))
        #expect(FileReference("src", in: directory) == nil)
        #expect(FileReference("src/missing.md:3", in: directory) == nil)
    }
}
