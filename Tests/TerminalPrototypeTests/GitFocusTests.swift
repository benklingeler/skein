import Foundation
import Testing
@testable import TerminalPrototype

@Suite(.takesTurns)
struct GitFocusTests {
    private func store(_ sandbox: GitSandbox, in place: String) -> WorkspaceStore {
        let store = WorkspaceStore(
            file: sandbox.folder.appending(path: "workspaces.json"),
            services: ShellServices(settings: sandbox.service.settings, git: sandbox.service)
        ) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        store.active.folder = sandbox.path(place)
        store.addTab(in: sandbox.path(place))
        return store
    }

    @Test func theRepositoryFollowsTheTerminal() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        let store = store(sandbox, in: "mine")
        let focus = GitFocus(store: store)
        #expect(!focus.isKnown && focus.repository == nil)
        try await sandbox.wait { focus.isKnown }
        #expect(focus.repository === repository && focus.folder == sandbox.path("mine"))

        var moves = 0
        focus.onMove = { moves += 1 }
        store.addTab(in: sandbox.path("hosts"))
        try await sandbox.wait { focus.repository == nil }
        #expect(moves == 1 && focus.folder == sandbox.path("hosts") && focus.canBeRepository)

        // A command makes a repository out of the folder.
        try await sandbox.git("init", "--quiet", in: "hosts")
        focus.look()
        try await sandbox.wait { focus.repository?.id == sandbox.path("hosts") }
        #expect(moves == 1, "the terminal is the same")

        // An open panel would show one repository, and its buttons would work on the other.
        focus.isPanelOpen = true
        try await sandbox.git("init", "--quiet", in: "hosts/gitlab.com")
        store.active.focusedPane?.directoryChanged(to: sandbox.path("hosts/gitlab.com"))
        try await sandbox.wait { focus.repository?.id == sandbox.path("hosts/gitlab.com") }
        #expect(moves == 2)
    }
}
