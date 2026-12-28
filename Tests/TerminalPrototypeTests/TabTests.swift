import AppKit
import Testing
@testable import TerminalPrototype

/// Moving, naming, closing and reopening tabs. No shell runs here.
struct TabTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-tabs-\(UUID().uuidString)")

    private func makeStore(starts: ((StartCommand?) -> Void)? = nil) -> WorkspaceStore {
        WorkspaceStore(file: folder.appending(path: "workspaces.json").withTwoWorkspaces) { _, directory, start in
            starts?(start)
            return TerminalSession(directory: directory, environment: [:])
        }
    }

    /// Three tabs in the first workspace, the second one split, and one tab in the second workspace.
    private func makeFilledStore() -> (store: WorkspaceStore, tabs: [[UUID]]) {
        let store = makeStore()
        store.open(store.workspaces[1])
        store.open(store.workspaces[0])
        store.addTab()
        store.split(.sideBySide)
        store.addTab()
        return (store, store.workspaces.flatMap { $0.tabs.map(\.tree.paneIDs) })
    }

    private func arrangement(_ store: WorkspaceStore) -> [[[UUID]]] {
        store.workspaces.map { $0.tabs.map(\.tree.paneIDs) }
    }

    @Test func aTabMovesWithItsSplitsAndTheUserStaysWhereTheyAre() {
        let (store, tabs) = makeFilledStore()
        let focused = store.active.focusedPaneID
        store.moveTab(of: tabs[1][1], to: store.workspaces[0], before: tabs[0][0])
        #expect(arrangement(store) == [[tabs[1], tabs[0], tabs[2]], [tabs[3]]])
        #expect(store.active.focusedPaneID == focused)
        store.moveTab(of: tabs[1][0], to: store.workspaces[1], before: nil)
        #expect(arrangement(store) == [[tabs[0], tabs[2]], [tabs[3], tabs[1]]])
        #expect(store.active === store.workspaces[0])
        #expect(store.active.focusedPaneID == focused)
        #expect(store.workspaces[1].panes.map(\.id) == tabs[3] + tabs[1])
        #expect(store.workspaces[1].focusedPaneID == tabs[3][0])
    }

    @Test func theUserFollowsTheirOwnTabIntoAnotherWorkspace() {
        let (store, tabs) = makeFilledStore()
        store.moveTab(of: tabs[2][0], to: store.workspaces[1], before: tabs[3][0])
        #expect(arrangement(store) == [[tabs[0], tabs[1]], [tabs[2], tabs[3]]])
        #expect(store.active === store.workspaces[1])
        #expect(store.active.focusedPaneID == tabs[2][0])
    }

    @Test func theMenuMovesATabOverTheEdgeOfItsWorkspace() {
        let (store, tabs) = makeFilledStore()
        store.moveTab(-1)
        #expect(arrangement(store) == [[tabs[0], tabs[2], tabs[1]], [tabs[3]]])
        store.moveTab(1)
        store.moveTab(1)
        #expect(arrangement(store) == [[tabs[0], tabs[1]], [tabs[2], tabs[3]]])
        store.moveTab(1)
        #expect(arrangement(store) == [[tabs[0], tabs[1]], [tabs[3], tabs[2]]])
        #expect(!store.canMoveTab(1))
        store.moveTab(-1)
        store.moveTab(-1)
        #expect(arrangement(store) == [[tabs[0], tabs[1], tabs[2]], [tabs[3]]])
        #expect(store.active.focusedPaneID == tabs[2][0])
    }

    @Test func workspacesMove() {
        let store = makeStore()
        store.addWorkspace()
        let ids = store.workspaces.map(\.id)
        store.move(store.workspaces[2], before: store.workspaces[0])
        #expect(store.workspaces.map(\.id) == [ids[2], ids[0], ids[1]])
        store.move(store.workspaces[0], before: nil)
        #expect(store.workspaces.map(\.id) == ids)
    }

    @Test func aClosedTerminalComesBackToItsPlace() throws {
        let (store, tabs) = makeFilledStore()
        let pane = try #require(store.workspaces[0].pane(tabs[1][0]))
        pane.directoryChanged(to: "/usr/share")
        pane.rename(to: "Server")
        store.remove(tabs[1][0])
        store.remove(tabs[0][0])
        #expect(arrangement(store) == [[[tabs[1][1]], tabs[2]], [tabs[3]]])
        store.reopen()
        store.reopen()
        #expect(arrangement(store) == [[tabs[0], tabs[1], tabs[2]], [tabs[3]]])
        let reopened = try #require(store.active.focusedPane)
        #expect(reopened.id == tabs[1][0])
        #expect(reopened.directory == "/usr/share")
        #expect(reopened.displayTitle == "Server")
        #expect(store.closed.last == nil)
    }

    @Test func aTerminalWhoseSplitChangedComesBackAsATab() {
        let (store, tabs) = makeFilledStore()
        store.remove(tabs[1][0])
        store.remove(tabs[1][1])
        store.reopen()
        #expect(arrangement(store)[0] == [tabs[0], [tabs[1][1]], tabs[2]])
        store.reopen()
        #expect(arrangement(store)[0] == [tabs[0], tabs[1], tabs[2]])
    }

    @Test func aClosedWorkspaceComesBackWithItsTabsAndSessions() throws {
        var starts: [StartCommand?] = []
        let store = makeStore { starts.append($0) }
        store.open(store.workspaces[0])
        store.split(.stacked)
        let session = UUID()
        let pane = try #require(store.active.focusedPane)
        pane.received(HookEvent(
            name: HookEvent.Name.userPromptSubmit.rawValue, sessionID: session.uuidString.lowercased(), source: nil
        ), isWatched: true)
        store.rename(store.active, to: "Shop")
        let tabs = store.active.tabs
        store.close(store.active)
        #expect(store.workspaces.count == 1)
        starts = []
        store.reopen()
        #expect(store.workspaces.map(\.name).first == "Shop")
        #expect(store.active === store.workspaces[0])
        #expect(store.active.tabs == tabs)
        #expect(starts == [nil, .resume(AgentSession(agent: .claude, id: session))])
    }

    @Test func aNameOutlivesTheTitlesOfProgramsAndARestart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = makeStore()
        store.open(store.active)
        let pane = store.panes[0]
        pane.rename(to: "  Server ")
        pane.titleChanged(to: "vim notes.md")
        #expect(pane.displayTitle == "Server")
        store.saveForQuit()
        let restarted = makeStore()
        #expect(restarted.panes[0].displayTitle == "Server")
        restarted.panes[0].rename(to: " ")
        #expect(restarted.panes[0].displayTitle == restarted.panes[0].automaticTitle)
    }
}

/// Where a dragged row would go.
struct SidebarDragTests {
    private let drag = SidebarDrag()
    private let workspaces = [UUID(), UUID(), UUID()]
    private let tabs = [UUID(), UUID(), UUID()]

    /// Two tabs in the first workspace, one in the second and a third workspace that is folded.
    private var sections: [SidebarDrag.Section] {
        [
            .init(workspace: workspaces[0], tabs: [tabs[0], tabs[1]]), .init(workspace: workspaces[1], tabs: [tabs[2]]),
            .init(workspace: workspaces[2], tabs: []),
        ]
    }

    init() {
        drag.width = 232
        let rows = [workspaces[0], tabs[0], tabs[1], workspaces[1], tabs[2], workspaces[2]]
        for (index, id) in rows.enumerated() {
            drag.frames[id] = CGRect(x: 0, y: Double(index) * 30, width: 200, height: 28)
        }
    }

    private func slot(for item: SidebarDrag.Item, at y: CGFloat, x: CGFloat = 40) -> SidebarDrag.Slot? {
        drag.move(item, to: CGPoint(x: x, y: y), in: sections)
        return drag.slot
    }

    @Test func aTabGoesBetweenTheNearestRows() {
        let tab = SidebarDrag.Item.tab(tabs[2])
        #expect(slot(for: tab, at: 0) == .init(y: 29, workspace: workspaces[0], before: tabs[0]))
        #expect(slot(for: tab, at: 50) == .init(y: 59, workspace: workspaces[0], before: tabs[1]))
        #expect(slot(for: tab, at: 95) == .init(y: 89, workspace: workspaces[0], before: nil))
        #expect(slot(for: tab, at: 110) == .init(y: 119, workspace: workspaces[1], before: tabs[2]))
        #expect(slot(for: tab, at: 900) == .init(y: 179, workspace: workspaces[2], before: nil))
    }

    @Test func aWorkspaceGoesBetweenWorkspaces() {
        let workspace = SidebarDrag.Item.workspace(workspaces[0])
        #expect(slot(for: workspace, at: 10)?.before == workspaces[0])
        #expect(slot(for: workspace, at: 80)?.before == workspaces[1])
        #expect(slot(for: workspace, at: 900) == .init(y: 181, workspace: nil, before: nil))
    }

    @Test func aRowLetGoOutsideTheSidebarStays() {
        #expect(slot(for: .tab(tabs[0]), at: 50) != nil)
        #expect(slot(for: .tab(tabs[0]), at: 50, x: 260) == nil)
        #expect(drag.end() == nil)
        #expect(drag.item == nil)
    }
}

struct SavedOutputTests {
    @Test func thePromptThatWaitsIsLeftOut() {
        #expect(SavedOutput.text(of: "~ % ls\nREADME.md\n~ % ", line: "") == "~ % ls\nREADME.md")
        #expect(SavedOutput.text(of: "~ % ls\nREADME.md\n~ % git st\n\n", line: "git st") == "~ % ls\nREADME.md")
        #expect(SavedOutput.text(of: "~ % ", line: "") == "")
        #expect(SavedOutput.text(of: "line 1\nline 2\n", line: nil) == "line 1\nline 2")
    }

    @Test func aPromptWithTwoLinesIsLeftOutWhole() {
        #expect(SavedOutput.text(of: "~/shop main\n❯ ls\nREADME.md\n\n~/shop main\n❯ ", line: "")
            == "~/shop main\n❯ ls\nREADME.md")
    }

    @Test func theNoteOfTheLastRestartDoesNotPileUp() {
        let screen = "~ % ls\nREADME.md\nRestored from 24 Dec 2026 at 10:00\n~ % "
        #expect(SavedOutput.text(of: screen, line: "") == "~ % ls\nREADME.md")
    }

    /// Whatever region the Mac is set to.
    @Test func theTimeIsWrittenInTheLanguageOfTheApp() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-output-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = SavedOutput(in: folder), pane = UUID()
        let parts = DateComponents(year: 2026, month: 12, day: 27, hour: 10, minute: 58)
        output.save("hello", for: pane, date: try #require(Calendar(identifier: .gregorian).date(from: parts)))
        let text = try String(contentsOf: output.file(for: pane), encoding: .utf8)
        #expect(text.replacing("\u{202F}", with: " ").contains("Restored from Dec 27, 2026 at 10:58 AM"))
    }

    @Test func onlyTheOwnerCanReadTheFilesAndOldOnesGo() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-output-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = SavedOutput(in: folder), kept = UUID(), old = UUID()
        output.save("hello", for: kept)
        output.save("hello", for: old)
        let file = output.file(for: kept)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try String(contentsOf: file, encoding: .utf8).contains("hello\nRestored from "))
        output.keepOnly([kept])
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(!FileManager.default.fileExists(atPath: output.file(for: old).path))
        output.save("", for: kept)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: [true, false])
    func aRestartShowsTheOutputAgain(isOn: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-pane-\(UUID().uuidString)")
        let settings = AppSettings()
        settings.restoresOutput = isOn
        let services = ShellServices(settings: settings, output: SavedOutput(in: folder))
        let first = try await PaneHarness(restarting: folder, services: services)
        try await first.wait { first.isEditingLine }
        first.type("echo $((40 + 2)) apples")
        first.press(.return)
        // Not only at the prompt, which could still be the one before the command.
        try await first.wait { first.pane.shell.last != nil && first.pane.shell.isAtPrompt }
        try await first.wait { first.pane.session.text.contains("42 apples") }
        first.quit()

        let second = try await PaneHarness(restarting: folder, services: services)
        defer { second.close() }
        try await second.wait { second.isEditingLine }
        try await second.resizeAndRunACommand()
        #expect(second.pane.session.text.contains("42 apples") == isOn)
        #expect(second.pane.session.text.contains("Restored from") == isOn)
        #expect(!FileManager.default.fileExists(atPath: SavedOutput(in: folder).file(for: second.pane.id).path))
        #expect(try await second.output(of: "echo \"[$TERMINAL_OUTPUT$_terminal_output]\"") == "[]")
    }
}
