import AppKit
import Testing
@testable import TerminalPrototype

/// Names and symbols for made-up projects, and how a workspace takes them.
nonisolated final class ProjectNameTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "project-name-\(UUID().uuidString)").standardizedFileURL

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ path: String) -> String { folder.appending(path: path).path }

    private func write(_ text: String = "", to path: String) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    // MARK: - Names

    @Test(arguments: [
        ("ticket-shop", "Ticket Shop"),("event_log", "Event Log"), ("acme-crm", "Acme CRM"),
        ("github-api", "GitHub API"), ("parser-v3", "Parser v3"), ("MyApp", "MyApp"), ("acme.dev", "acme.dev"),
        (".dotfiles", ".dotfiles"), ("acme/website", "Acme Website"), ("Code/website", "Website"),
        ("website", "Website"), ("", "Home"),
    ])
    func aFolderNameBecomesReadable(path: String, name: String) {
        let home = URL(filePath: "/Users/me", directoryHint: .isDirectory)
        #expect(ProjectName.fromPath(path.isEmpty ? home : home.appending(path: path), home: home) == name)
    }

    @Test(arguments: [
        ("# Skein\n\nA terminal", "Skein"),
        ("Skein\n=====\n", "Skein"),
        ("<p align=\"center\"><img src=\"a.png\" alt=\"The app icon\"></p>\n\n<h1 align=\"center\">Heron</h1>", "Heron"),
        ("<p>\n<img alt=\"Acme Flow: every stream, one view\" src=\"a.png\">\n</p>", "Acme Flow"),
        ("# ![Acme Logo](logo.svg)", "Acme"),
        ("# 🚀 Welcome to **Acme** [Shop](https://example.com)", "Acme Shop"),
        ("# Acme GmbH — Website & CMS", "Acme GmbH"),
        ("```sh\n# Install\n```\n# Acme Shop", "Acme Shop"),
    ])
    func theReadmeNamesTheProject(readme: String, name: String) {
        #expect(ProjectName.title(ofReadme: readme) == name)
    }

    @Test(arguments: [
        "", "No heading", "# README", "# Getting Started with Create React App", "# React + TypeScript + Vite",
        "# Astro Starter Kit: Basics", "# acme-internal-router", "# @acme/router", "# Website", "# {{ name }}",
        "# A long sentence that explains what the project is good for", "![Build Status](https://example.com/a.svg)",
    ])
    func aHeadingThatIsNoNameDoesNotCount(readme: String) {
        #expect(ProjectName.title(ofReadme: readme) == nil)
    }

    @Test func theProjectComesBeforeTheFolder() async throws {
        try write("# Skein", to: "terminal/README.md")
        try write(to: "terminal/.git/HEAD")
        try write(to: "terminal/site/index.html")
        #expect(await ProjectName.proposals(for: path("terminal")) == ["Skein", "Terminal"])
        #expect(await ProjectName.proposals(for: path("terminal/site")) == ["Skein Site", "Site"])
        try write("Bird\n", to: "terminal/.idea/.name")
        #expect(await ProjectName.proposals(for: path("terminal")).first == "Bird")
    }

    @Test func aMissingFolderIsCalledAfterItsPath() async {
        #expect(await ProjectName.proposals(for: path("not-there")) == ["Not There"])
    }

    // MARK: - Symbols

    @Test func everySymbolExists() {
        for symbol in Set(ProjectSymbol.symbols.values) {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
        }
    }

    @Test(arguments: [
        ("Ticket Shop", "/a", "cart"), ("Paper Companies", "/a", "building.2"), ("Skein", "/a/terminal", "terminal"),
        ("Downloads", "/a/Downloads", "arrow.down.to.line"), ("Workspace 2", "/Users/me", nil), ("", "", nil),
    ])
    func theLastWordThatFitsChoosesTheSymbol(name: String, folder: String, symbol: String?) {
        #expect(ProjectSymbol.find(name: name, folder: folder) == symbol)
    }

    // MARK: - Workspaces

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
        #expect(workspace.name == "Workspace 1")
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
        #expect(makeStore().workspaces.map(\.hasOwnName) == [false, false, false, true])
    }

    @MainActor @Test func namesFromBeforeAreTakenForWhatTheyWere() throws {
        try write(
            ##"""
            {"activeIndex": 0, "workspaces": [
                {"name": "Workspace 2", "folder": "/a", "tabs": [], "selectedIndex": 0, "panes": []},
                {"name": "terminal", "folder": "/a/terminal", "tabs": [], "selectedIndex": 0, "panes": []},
                {"name": "Client", "folder": "/a/terminal", "tabs": [], "selectedIndex": 0, "panes": []}
            ]}
            """##, to: "workspaces.json"
        )
        let store = makeStore()
        #expect(store.damage == nil)
        #expect(store.workspaces.map(\.hasOwnName) == [false, false, true])
        #expect(store.workspaces.map(\.name) == ["Workspace 2", "terminal", "Client"])
    }
}
