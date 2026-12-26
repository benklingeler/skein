import AppKit
import Testing
@testable import TerminalPrototype

struct LayoutTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-layouts-\(UUID().uuidString)")

    private func makeStore(starts: ((String, StartCommand?) -> Void)? = nil) -> WorkspaceStore {
        WorkspaceStore(file: folder.appending(path: "workspaces.json")) { _, directory, start in
            starts?(directory, start)
            return TerminalSession(directory: directory, environment: [:])
        }
    }

    @Test func aWorkspaceOpensAgainWithItsSplitsAndCommands() throws {
        var starts: [(String, StartCommand?)] = []
        let store = makeStore { starts.append(($0, $1)) }
        store.addWorkspace(folder: "/usr", name: "Shop")
        store.split(.sideBySide)
        store.active.resize(try #require(splitID(store.active.tree)), to: 0.3)
        store.addTab(in: "/usr/bin")
        store.active.panes[0].shell.received(.started(command: "npm run dev", prompt: ""))
        store.active.panes[2].rename(to: "Logs")

        var layout = SavedLayout(store.active)
        #expect(layout.terminals.map(\.command) == ["npm run dev", "", ""])
        #expect(layout.summary == "3 terminals in /usr")
        layout.terminals[2].command = "tail -f log"
        layout.terminals[1].folder = "/nowhere"
        starts = []
        store.open(layout)
        store.open(layout)

        #expect(starts.map(\.0) == ["/usr", "/usr", "/usr/bin"] + ["/usr", "/usr", "/usr/bin"])
        #expect(starts.map(\.1).prefix(3) == [.command("npm run dev"), nil, .command("tail -f log")])
        let (first, second) = (store.workspaces[store.workspaces.count - 2], store.active)
        #expect(second.name == "Shop" && second.hasOwnName)
        #expect(second.tabs.map(\.tree.paneIDs.count) == [2, 1])
        #expect(second.selectedIndex == 1)
        #expect(second.panes.map(\.name) == [nil, nil, "Logs"])
        #expect(second.panes.map(\.startsHidden) == [true, false, true])
        guard case let .split(split) = second.tabs[0].tree else { Issue.record("no split"); return }
        #expect(split.fraction == 0.3)
        #expect(Set(first.panes.map(\.id)).isDisjoint(with: second.panes.map(\.id)))
    }

    private func splitID(_ tree: SplitTree?) -> UUID? {
        if case let .split(split) = tree { split.id } else { nil }
    }

    /// Two terminals must not go on with the same session.
    @Test func anAgentStartsANewSession() {
        let store = makeStore()
        store.addTab()
        let session = UUID()
        let pane = store.active.panes[0]
        pane.received(HookEvent(name: "UserPromptSubmit", sessionID: session.uuidString), isWatched: true)
        #expect(SavedLayout(store.active).terminals[0].command == "claude")
        pane.shell.received(.started(command: "claude --resume \(session.uuidString.lowercased())", prompt: ""))
        #expect(SavedLayout(store.active).terminals[0].command == "claude")
        pane.shell.received(.started(command: "claude --model haiku", prompt: ""))
        #expect(SavedLayout(store.active).terminals[0].command == "claude --model haiku")
    }

    @Test func layoutsSurviveARestart() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspaces = makeStore()
        workspaces.addTab()
        let file = folder.appending(path: "layouts.json")
        let store = LayoutStore(file: file)
        var layout = SavedLayout(workspaces.active)
        layout.name = " "
        layout.folder = "/tmp/shop"
        layout.terminals[0].command = " make \n"
        store.save(layout)
        #expect(store.layouts.map(\.name) == ["shop"])
        layout.name = "Shop"
        store.save(layout)
        let again = LayoutStore(file: file)
        #expect(again.layouts == store.layouts)
        #expect(again.layouts.map(\.name) == ["Shop"] && again.layouts[0].terminals[0].command == "make")
        again.remove(layout.id)
        #expect(LayoutStore(file: file).layouts.isEmpty)
    }

    @Test func theSearchOpensOneOrSavesTheWorkspace() {
        let store = makeStore()
        store.addTab()
        var layout = SavedLayout(store.active)
        layout.name = "Shop"
        store.services.layouts.save(layout)
        var isSaved = false
        let search = QuickSearch.layouts(in: store) { isSaved = true }
        #expect(search.results.map(\.title) == ["Shop", "Save Workspace as Layout…"])
        for result in search.results {
            if case let .finish(act) = result.choose() { act() }
        }
        #expect(isSaved && store.active.name == "Shop")
        let all = QuickSearch.commands(of: NSMenu(), store: store, perform: { _ in }, insert: { _ in })
        all.text = "shop"
        #expect(all.results.contains { $0.id == "layout \(layout.id)" })
    }

    /// A server has to run even if its tab is not the open one.
    @Test func commandsStartInTabsThatNobodyLooksAt() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 600), styleMask: [.borderless],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = PaneAreaView(store: harness.store, onNewPane: {}, onOpenFile: {})
        window.orderBack(nil)
        defer { window.close() }
        harness.store.addTab()
        harness.store.addTab()
        var layout = SavedLayout(harness.store.active)
        layout.terminals[0].command = "echo \"it's\" $((40 + 2)); tput cols"
        layout.terminals[1].command = ""
        harness.store.open(layout)
        let panes = harness.store.active.panes
        func columns() -> Int? {
            guard let lines = panes[0].shell.lastOutput?.split(separator: "\n"), lines.first == "it's 42" else { return nil }
            return lines.dropFirst().first.flatMap { Int($0) }
        }
        // The shell can tell the end before the terminal has drawn the output.
        try await harness.wait { columns() != nil }
        #expect((columns() ?? 0) > 80, "it has the width of the window")
        #expect(!panes[1].hasStarted, "nothing waits there")
        #expect(panes[2].hasStarted)
    }
}
