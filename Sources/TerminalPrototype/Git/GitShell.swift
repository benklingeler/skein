import Foundation

nonisolated extension String {
    /// What a command prints, without the end of its last line.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Git in one repository.
nonisolated struct GitShell: Sendable {
    let program: GitProgram
    let folder: GitFolder
    /// What signs in to a host over HTTPS, if an account of the app belongs to it.
    var access: [String: String] = [:]
    var said: (@Sendable (String) -> Void)?

    /// Hooks of the user run in some commands, and tests in them take their time.
    private static let patience: Duration = .seconds(900)

    @discardableResult
    func callAsFunction(_ arguments: String..., input: String = "") async throws -> String {
        try await run(arguments, input: input)
    }

    /// Another git can be at work in the same repository, such as the one of an agent. Mostly it is done in a moment.
    @discardableResult
    func run(_ arguments: [String], input: String = "") async throws -> String {
        var tries = 0
        while true {
            do {
                return try await program.run(
                    arguments, in: folder.root, input: input, with: access, timeout: Self.patience, said: said
                )
            } catch let failure as GitFailure where failure.reason == .locked && tries < 5 {
                tries += 1
                try await Task.sleep(for: .milliseconds(200 * tries))
            }
        }
    }

    /// A command that works on files. Their names go through the input, because there can be many, and nothing in them
    /// acts as a pattern.
    func run(_ arguments: [String], files: [String]) async throws {
        guard !files.isEmpty else { return }
        try await run(
            ["--literal-pathspecs"] + arguments + ["--pathspec-from-file=-", "--pathspec-file-nul"],
            input: files.joined(separator: "\0")
        )
    }

    func answer(_ arguments: String...) async -> String? {
        await program.answer(arguments, in: folder.root)
    }

    func state() async throws -> GitState { try await GitState.read(folder, with: program) }

    /// The commit that new changes are compared with, or an empty folder before the first one.
    func base() async throws -> String {
        if let head = await answer("rev-parse", "--verify", "--quiet", "HEAD") { return head.trimmed }
        return try await emptyTree()
    }

    func emptyTree() async throws -> String { try await run(["hash-object", "-t", "tree", "--stdin"]).trimmed }

    /// Lets git ask the app for the token of an account. The token stays out of the arguments, which every program on
    /// the Mac can read, and only its own server gets it: submodules can lie anywhere. The first, empty helper takes
    /// back the ones from the settings of git: they know only one account for each host, and would keep a copy of the
    /// token.
    static func access(to server: String, username: String, token: String) -> [String: String] {
        let name = "credential.https://\(server).helper"
        return [
            "GIT_CONFIG_COUNT": "2",
            "GIT_CONFIG_KEY_0": name, "GIT_CONFIG_VALUE_0": "",
            "GIT_CONFIG_KEY_1": name,
            "GIT_CONFIG_VALUE_1": #"!f() { test "$1" = get && printf 'username=%s\npassword=%s\n' "$SKEIN_USER" "$SKEIN_TOKEN"; }; f"#,
            "SKEIN_USER": username, "SKEIN_TOKEN": token,
        ]
    }
}
