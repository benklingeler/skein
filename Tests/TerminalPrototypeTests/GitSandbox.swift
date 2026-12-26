import Foundation
import SkeinLink
import Testing
@testable import TerminalPrototype

/// A folder with repositories, and a git that knows nothing about whoever runs the tests. Folders stand in for hosts:
/// "git@gitlab.com:acme/shop.git" is the folder "hosts/gitlab.com/acme/shop.git".
final class GitSandbox {
    let folder: URL
    let service: GitService
    private let environment: [String: String]

    /// The tools are scripts that stand in for gh, glab and ssh, which know the accounts of whoever runs the tests.
    init(
        settings: AppSettings = AppSettings(), accounts: AccountStore = AccountStore(), ssh: String = "",
        tools: [String: String] = [:]
    ) throws {
        // The path that git gives, without the link that macOS has for the folder.
        let folder = URL(filePath: "/private" + FileManager.default.temporaryDirectory.path)
            .appending(path: "skein-git-\(UUID().uuidString)")
        self.folder = folder
        try FileManager.default.createDirectory(at: folder.appending(path: "home"), withIntermediateDirectories: true)
        let hosts = ["gitlab.com", "github.com", "work.example"].map { host in
            """
            [url "\(folder.path)/hosts/\(host)/"]
                insteadOf = git@\(host):
                insteadOf = git@\(host)-work:
                insteadOf = https://\(host)/
            """
        }
        try Data("""
        [user]
            name = Ada Example
            email = ada@example.com
        [init]
            defaultBranch = main
        \(hosts.joined(separator: "\n"))
        """.utf8).write(to: folder.appending(path: "gitconfig"))
        let programs = folder.appending(path: "bin")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        for (name, script) in ["gh": "exit 1", "glab": "exit 1", "ssh": "exit 255"].merging(tools, uniquingKeysWith: { $1 }) {
            try Self.write(script: script, to: programs.appending(path: name))
        }
        environment = [
            "PATH": "\(programs.path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "HOME": folder.appending(path: "home").path,
            "GIT_CONFIG_GLOBAL": folder.appending(path: "gitconfig").path, "GIT_CONFIG_NOSYSTEM": "1",
        ]
        service = GitService(settings: settings, accounts: accounts, environment: environment) { SSHConfig(ssh) }
        service.trash = { file in
            let trash = folder.appending(path: "trash")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            let place = trash.appending(path: file.lastPathComponent)
            try FileManager.default.moveItem(at: file, to: place)
            return place
        }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func path(_ name: String) -> String { folder.appending(path: name).path }

    // MARK: - Set up

    private static func write(script: String, to file: URL) throws {
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    /// Something that git runs at a certain point, such as before a push.
    func hook(_ name: String, in git: String, _ script: String) throws {
        try Self.write(script: script, to: folder.appending(path: "\(git)/hooks/\(name)"))
    }

    /// Does not hold up the main thread, because all tests share it.
    @discardableResult
    func git(_ arguments: String..., in place: String) async throws -> String {
        let program: URL = try #require(GitProgram.find(in: "/opt/homebrew/bin:/usr/bin"))
        let result = try await LocalCommand.run(
            program, arguments, environment: environment, folder: folder.appending(path: place), timeout: .seconds(60)
        )
        guard result.status == 0 else {
            throw GitFailure(.other, said: "git \(arguments.joined(separator: " ")): \(result.output)\(result.errors)")
        }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func write(_ text: String, to file: String) throws {
        let file = folder.appending(path: file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func text(of file: String) -> String? { try? String(contentsOf: folder.appending(path: file), encoding: .utf8) }

    /// An empty repository on a host, or one with a first commit.
    func host(_ path: String, on host: String = "gitlab.com", isEmpty: Bool = false) async throws {
        let place = "hosts/\(host)/\(path).git"
        try FileManager.default.createDirectory(at: folder.appending(path: place), withIntermediateDirectories: true)
        try await git("init", "--bare", "--quiet", in: place)
        guard !isEmpty else { return }
        let start = "start-\(UUID().uuidString)"
        try await git("clone", "--quiet", "git@\(host):\(path).git", start, in: "")
        try write("one\ntwo\nthree\n", to: "\(start)/list.txt")
        try await commit("First", in: start)
        try await git("push", "--quiet", "origin", "main", in: start)
        try FileManager.default.removeItem(at: folder.appending(path: start))
    }

    func commit(_ message: String, in place: String) async throws {
        try await git("add", "--all", in: place)
        try await git("commit", "--quiet", "--message", message, in: place)
    }

    /// A clone of "git@gitlab.com:acme/shop.git", as someone else would have it too.
    func clone(_ path: String = "acme/shop", on host: String = "gitlab.com", to place: String) async throws {
        try await git("clone", "--quiet", "git@\(host):\(path).git", place, in: "")
    }

    // MARK: - App

    func repository(_ place: String) async throws -> GitRepository {
        let folder = try #require(GitFolder(root: path(place)))
        let repository = service.repository(folder)
        await repository.refresh()
        return repository
    }

    /// The repository "shop" on a host and in the folder "mine", and what someone else has in "other".
    func shop() async throws -> GitRepository {
        try await host("acme/shop")
        try await clone(to: "mine")
        try await clone(to: "other")
        return try await repository("mine")
    }

    /// Waits for something that began without a task to wait for. While the whole suite runs, that can take a while.
    func wait(
        every pause: Duration = .milliseconds(10), for condition: () -> Bool, at place: SourceLocation = #_sourceLocation
    ) async throws {
        let end = ContinuousClock.now + .seconds(30)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: pause) }
        try #require(condition(), sourceLocation: place)
    }

    /// Someone else pushes a change.
    func otherPushes(_ text: String, to file: String = "list.txt", message: String = "Theirs") async throws {
        try await git("pull", "--quiet", "--rebase", in: "other")
        try write(text, to: "other/\(file)")
        try await commit(message, in: "other")
        try await git("push", "--quiet", in: "other")
    }
}

/// Lets only a few tests work with repositories at once. Each of them starts dozens of programs, and the shells that
/// other tests wait for would get no share of the Mac.
struct GitTurns: SuiteTrait, TestTrait, TestScoping {
    let isRecursive = true
    @MainActor private static var free = 4
    @MainActor private static var line: [CheckedContinuation<Void, Never>] = []

    @MainActor func provideScope(
        for _: Test, testCase _: Test.Case?, performing test: @concurrent @Sendable () async throws -> Void
    ) async throws {
        if Self.free > 0 { Self.free -= 1 } else { await withCheckedContinuation { Self.line.append($0) } }
        defer { if Self.line.isEmpty { Self.free += 1 } else { Self.line.removeFirst().resume() } }
        try await test()
    }
}

extension Trait where Self == GitTurns {
    static var takesTurns: Self { Self() }
}
