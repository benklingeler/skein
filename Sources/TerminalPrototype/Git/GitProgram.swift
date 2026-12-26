import Foundation
import SkeinLink

/// The git of the user, run in the background. It never asks anything, because nobody would see the question.
nonisolated struct GitProgram: Sendable {
    let program: URL
    let environment: [String: String]

    /// Nil as long as this Mac has no git.
    init?(path: String, environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let program = Self.find(in: path) else { return nil }
        var environment = CommandAssistant.cleaned(environment)
        // The first four would lead every command to the repository from which the app was started.
        for name in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX", "LC_ALL", "LC_MESSAGES"] {
            environment[name] = nil
        }
        environment.merge([
            "PATH": path,
            // The app reads what git says.
            "LANG": "en_US.UTF-8",
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_ASKPASS": "/usr/bin/false",
            "SSH_ASKPASS": "/usr/bin/false",
            "SSH_ASKPASS_REQUIRE": "force",
            // The app has a field for messages. Where git would open an editor, it takes its own text.
            "GIT_EDITOR": "true",
            "GIT_SEQUENCE_EDITOR": "true",
            "GIT_MERGE_AUTOEDIT": "no",
        ]) { $1 }
        self.program = program
        self.environment = environment
    }

    /// Until the first shell says where programs are, the app only knows the folders of macOS, so it looks in the usual
    /// ones too.
    static func find(in path: String) -> URL? {
        guard let git = LocalCommand.find("git", in: path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin") else { return nil }
        // Without the developer tools, this one only opens a window that wants to install them.
        return git.path == "/usr/bin/git" && !hasDeveloperTools ? nil : git
    }

    private static var hasDeveloperTools: Bool {
        [
            "/Library/Developer/CommandLineTools", "/var/db/xcode_select_link",
            "/Applications/Xcode.app/Contents/Developer",
        ].contains { FileManager.default.isExecutableFile(atPath: $0 + "/usr/bin/git") }
    }

    /// Returns what the command printed. "said" gets the lines that report its progress.
    @discardableResult
    func run(
        _ arguments: [String], in folder: String, input: String = "", with extra: [String: String] = [:],
        timeout: Duration = .seconds(30), said: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        let result: LocalCommand.Result
        do {
            result = try await LocalCommand.run(
                program, arguments, input: input, environment: environment.merging(extra) { $1 },
                folder: URL(filePath: folder, directoryHint: .isDirectory), timeout: timeout, said: said
            )
        } catch LocalCommand.Failure.tooSlow {
            throw GitFailure(.tooSlow)
        } catch let LocalCommand.Failure.noStart(reason) {
            throw GitFailure(.other, said: reason)
        }
        guard result.status == 0 else { throw GitFailure(of: result) }
        return result.output
    }

    /// For questions with an answer that can be missing, such as the parent of the first commit.
    func answer(_ arguments: [String], in folder: String, input: String = "") async -> String? {
        try? await run(arguments, in: folder, input: input)
    }

    /// The last thing that a long command said about how far it is, such as "Receiving objects 45%".
    static func progress(in text: String) -> String? {
        text.matches(of: /([A-Z][a-z]+ [a-z]+):\s+(\d+)%/).last.map { "\($0.1) \($0.2)%" }
    }
}
