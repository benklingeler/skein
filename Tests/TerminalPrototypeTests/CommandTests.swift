import Foundation
import Testing
@testable import SkeinLink
@testable import TerminalPrototype

struct CommandTests {
    private let folder: URL
    private var directory: String { folder.path(percentEncoded: false) }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "terminal-command-\(UUID().uuidString)")
            .standardizedFileURL
        try FileManager.default.createDirectory(at: folder.appending(path: "my site"), withIntermediateDirectories: true)
        try Data("text".utf8).write(to: folder.appending(path: "notes.md"))
    }

    private func opened(_ arguments: String...) throws -> OpenRequest? {
        guard case let .open(request) = try Command(arguments, in: directory) else { return nil }
        return request
    }

    @Test func foldersFilesAndWorkspacesAreUnderstood() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = "\(directory)/my site"
        #expect(try opened() == OpenRequest(path: directory))
        #expect(try opened("my site/") == OpenRequest(path: site))
        #expect(try opened("my site/..") == OpenRequest(path: directory))
        #expect(try opened(site) == OpenRequest(path: site))
        #expect(try opened("notes.md:12") == OpenRequest(path: "\(directory)/notes.md", line: 12))
        #expect(try opened("-w") == OpenRequest(path: directory, inNewWorkspace: true))
        #expect(try opened("-w", "my site", "-n", "Site")
            == OpenRequest(path: site, inNewWorkspace: true, workspaceName: "Site"))
        #expect(try Command(["--help"], in: directory) == .help)
    }

    @Test func messagesForThePaneAreUnderstood() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "status"), withIntermediateDirectories: true)
        #expect(try Command(["status", "Tests,", "2 of 3\n"], in: directory) == .tell(.status("Tests, 2 of 3")))
        #expect(try Command(["status", "--clear"], in: directory) == .tell(.status("")))
        #expect(try Command(["notify", "Done"], in: directory) == .tell(.notify("Done")))
        #expect(try Command(["notify", "--help"], in: directory) == .help)
        #expect(try Command(["shell"], in: directory) == .shell)
        #expect(try Command(["hook"], in: directory) == .hook(.claude))
        #expect(try Command(["hook", "gemini"], in: directory) == .hook(.gemini))
        #expect(try Command(["install"], in: directory) == .install([]))
        #expect(try Command(["install", "Codex", "codex", "gemini"], in: directory) == .install([.codex, .gemini]))
        #expect(try Command(["uninstall", "claude"], in: directory) == .uninstall([.claude]))
        #expect(try Command(["install", "--help"], in: directory) == .help)
        #expect(try opened("./status") == OpenRequest(path: "\(directory)/status"))
    }

    @Test(arguments: [
        ["missing"], ["my site:3"], ["-w", "notes.md"], ["-n", "Site"], ["-w", "-n"], ["-x"], ["notes.md", "my site"],
        ["--", "-w"], ["status"], ["notify", " "], ["install", "vim"],
    ])
    func mistakesAreReported(arguments: [String]) {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: Command.Failure.self) { try Command(arguments, in: directory) }
    }

    @Test func aRequestWaitsForTheAppAndReachesIt() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (requests, continuation) = AsyncStream.makeStream(of: OpenRequest.self)
        let integration = try AgentIntegration(folder: folder) { continuation.yield($0) } handler: { _, _ in }
        try await integration.start()
        defer { integration.stop() }
        let request = OpenRequest(path: directory, inNewWorkspace: true, workspaceName: "Site")

        // Left behind by an app that crashed.
        try Connection(port: 9, token: "old").write(to: folder)
        await #expect(throws: Command.Failure.self) {
            try await request.send(to: folder, within: .milliseconds(300)) {}
        }

        try await request.send(to: folder) { try integration.acceptCommands() }
        continuation.finish()
        var received: [OpenRequest] = []
        for await request in requests { received.append(request) }
        #expect(received == [request])

        let file = Connection.file(in: folder).path(percentEncoded: false)
        let permissions = try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        integration.stop()
        #expect(!FileManager.default.fileExists(atPath: file))
    }

    @Test func theAppOpensWhatIsAskedFor() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var starts: [StartCommand?] = []
        let store = WorkspaceStore(file: folder.appending(path: "workspaces.json")) { _, directory, start in
            starts.append(start)
            return TerminalSession(directory: directory, environment: [:])
        }
        store.open(OpenRequest(path: "/usr/share"))
        #expect(store.active === store.workspaces[0])
        #expect(store.active.focusedPane?.directory == "/usr/share")

        store.open(OpenRequest(path: "\(directory)/my site", inNewWorkspace: true))
        #expect(store.workspaces.map(\.name).last == "My Site")
        #expect(store.active === store.workspaces[2])
        #expect(store.active.panes.map(\.directory) == ["\(directory)/my site"])

        store.open(OpenRequest(path: "\(directory)/notes.md", line: 3))
        #expect(starts == [nil, nil, .edit(FileReference(path: "\(directory)/notes.md", line: 3))])

        store.close(store.active)
        #expect(store.active === store.workspaces[1])
        #expect(store.active.panes.count == 1)
        store.close(store.workspaces[0])
        store.close(store.workspaces[0])
        #expect(store.workspaces.count == 1)
    }

    @Test func theBranchOfAFolderIsFound() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let git = folder.appending(path: ".git/worktrees/site")
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feature/login\n".utf8).write(to: folder.appending(path: ".git/HEAD"))
        #expect(GitBranch.current(in: "\(directory)/my site") == "feature/login")

        try Data("0123456789abcdef\n".utf8).write(to: git.appending(path: "HEAD"))
        try Data("gitdir: ../.git/worktrees/site\n".utf8).write(to: folder.appending(path: "my site/.git"))
        #expect(GitBranch.current(in: "\(directory)/my site") == "0123456")
        #expect(GitBranch.current(in: "/usr") == nil)
    }
}
