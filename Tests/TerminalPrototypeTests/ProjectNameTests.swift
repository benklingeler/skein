import Foundation
import Testing
@testable import TerminalPrototype

/// How a workspace takes the names of made-up projects.
nonisolated final class ProjectNameTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "project-name-\(UUID().uuidString)").standardizedFileURL

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ path: String) -> String { folder.appending(path: path).path }

    private func write(_ text: String, to path: String) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @MainActor private func makeStore() -> WorkspaceStore {
        WorkspaceStore(file: folder.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
    }

    /// The store takes the name in a task of its own once the search is done.
    @MainActor private func settle(_ workspace: Workspace) async {
        await workspace.nameSearch?.value
        for _ in 0 ..< 10 { await Task.yield() }
    }

    @MainActor @Test func aNewWorkspaceIsCalledAfterItsProject() async throws {
        try write("# Skein", to: "terminal/README.md")
        let store = makeStore()
        store.addWorkspace(folder: path("terminal"))
        #expect(store.active.name == "Terminal")
        await settle(store.active)
        #expect(store.active.name == "Skein")
        store.addWorkspace(folder: path("terminal"), name: "Mine")
        await settle(store.active)
        #expect(store.active.name == "Mine")
    }

    @MainActor @Test func twoWorkspacesNeverGetTheSameName() async throws {
        try write("# Skein", to: "terminal/README.md")
        try write("# Skein", to: "fix-login/README.md")
        let store = makeStore()
        for name in ["terminal", "fix-login", "terminal"] {
            store.addWorkspace(folder: path(name))
            await settle(store.active)
        }
        #expect(store.workspaces.suffix(3).map(\.name) == ["Skein", "Fix Login", "Skein 2"])
    }

    @MainActor @Test func anotherFolderBringsAnotherNameUnlessTheUserChoseIt() async throws {
        try write("# Skein", to: "terminal/README.md")
        try write("# Heron", to: "messages/README.md")
        let store = makeStore()
        let workspace = store.workspaces[0]
        #expect(workspace.name == "Home")
        await store.changeFolder(of: workspace, to: path("terminal"))
        await settle(workspace)
        #expect(workspace.name == "Skein")
        #expect(workspace.offeredName == nil)

        store.rename(workspace, to: "Mine")
        await store.changeFolder(of: workspace, to: path("messages"))
        #expect(workspace.name == "Mine")
        #expect(workspace.offeredName == "Heron")
        workspace.offeredName = nil

        store.rename(workspace, to: " ")
        await settle(workspace)
        #expect(workspace.name == "Heron")
        await store.changeFolder(of: workspace, to: path("terminal"))
        await settle(workspace)
        #expect(workspace.name == "Skein")
        #expect(workspace.offeredName == nil)
    }

    @MainActor @Test func aNameTypedDuringTheSearchStays() async throws {
        try write("# Skein", to: "terminal/README.md")
        let store = makeStore()
        store.addWorkspace(folder: path("terminal"))
        store.rename(store.active, to: "Mine")
        await settle(store.active)
        #expect(store.active.name == "Mine")
    }

    @MainActor @Test func aRestartKnowsWhichNamesTheUserChose() async throws {
        let store = makeStore()
        store.addWorkspace(folder: path("terminal"))
        store.addWorkspace(folder: path("terminal"), name: "Mine")
        store.saveForQuit()
        #expect(makeStore().workspaces.map(\.hasOwnName) == [false, false, true])
    }
}
