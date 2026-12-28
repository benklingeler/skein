import Foundation
import Testing
@testable import TerminalPrototype

/// Git signs in with the keys that the user's shell knows, such as the ones in 1Password. The app itself starts without
/// them.
@Suite(.serialized)
struct ShellKeysTests {
    private nonisolated static let startup = [
        "/bin/bash": (".bash_profile", "export SSH_AUTH_SOCK=/tmp/skein-keys"),
        "/opt/homebrew/bin/fish": (".config/fish/config.fish", "set -gx SSH_AUTH_SOCK /tmp/skein-keys"),
    ]

    private nonisolated static var shells: [String] {
        startup.keys.filter(FileManager.default.isExecutableFile).sorted()
    }

    /// As the app starts from the Dock.
    private let services = ShellServices(git: GitService(environment: ["PATH": "/usr/bin:/bin"]))

    @Test(arguments: shells)
    func bashAndFishSayWhereTheKeysAre(shell: String) async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "terminal-keys-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let (file, text) = try #require(Self.startup[shell])
        let place = home.appending(path: file)
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: place)
        // The login program, which starts every shell, sets the home folder of the user again.
        let program = home.appending(path: (shell as NSString).lastPathComponent)
        try Data("#!/bin/sh\nunset XDG_CONFIG_HOME XDG_DATA_HOME\nHOME='\(home.path)' exec \(shell) \"$@\"\n".utf8)
            .write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)

        let harness = try await PaneHarness(directory: home.path, services: services, shell: program.path)
        defer { harness.close() }
        try await harness.wait { services.git.tools.environment["SSH_AUTH_SOCK"] == "/tmp/skein-keys" }
    }

    @Test func zshSaysWhereTheKeysAre() async throws {
        let harness = try await PaneHarness(services: services)
        defer { harness.close() }
        let keys = try await harness.output(of: #"echo "$SSH_AUTH_SOCK";"#)
        // The message of the shell and the text in the terminal come on two ways, and the text can be first.
        try await harness.wait { services.git.tools.environment["SSH_AUTH_SOCK", default: ""] == keys }
        #expect(services.git.program != nil)
    }

    @Test func theMessageCanBeWithoutThem() {
        func message(_ fields: String...) -> ShellMessage? { ShellMessage(Data(fields.joined(separator: "\0").utf8)) }
        #expect(message("shell", "/bin", "/h") == .shell(path: "/bin", history: "/h", keys: nil))
        #expect(message("shell", "/bin", "/h", "/tmp/a") == .shell(path: "/bin", history: "/h", keys: "/tmp/a"))
    }
}
