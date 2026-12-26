import Foundation
import SkeinLink

/// A command line agent that writes commands. It is the user's own program with the user's own account. None of them
/// may change anything: Claude gets no tools, Codex and Gemini can only read, Antigravity is denied files and commands.
nonisolated enum CommandAssistant: String, CaseIterable, Sendable {
    /// In the order in which the app looks for them.
    case claude, codex, gemini, agy, ollama

    var title: String { self == .agy ? "Antigravity" : rawValue.capitalized }

    /// What the answer has to look like.
    static let instructions = """
    You turn a question into one command line for the terminal of a Mac, for the shell that the question names.
    Answer with exactly two lines, without Markdown.
    Line 1: the command, on one line, ready to run. If no command can do it, write only: none
    Line 2: one short sentence that says what the command does. Say so if it deletes or overwrites something.
    The command runs in the folder of the question. Do not change to that folder and do not write its path.
    Never use sudo unless the question asks for it.
    """

    /// The instructions go where the program takes them, and before the question where it has no place for them.
    private func call(_ question: String, model: String?) -> (arguments: [String], input: String) {
        let whole = Self.instructions + "\n\n" + question
        return switch self {
        case .claude:
            ([
                "-p", "--model", "haiku", "--tools", "", "--no-session-persistence", "--strict-mcp-config",
                "--setting-sources", "", "--disable-slash-commands", "--system-prompt", Self.instructions,
            ], question)
        case .codex:
            ([
                "exec", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only", "--color", "never",
                "-c", #"model_reasoning_effort="low""#, "-",
            ], whole)
        case .gemini:
            (["-m", "gemini-2.5-flash", "--approval-mode", "plan", "--skip-trust", "-e", "none", "-p", Self.instructions],
             question)
        case .agy:
            // It takes plain text only as an argument, which every program on the Mac can see.
            ([
                "--input-format", "stream-json", "--output-format", "stream-json", "--mode", "default",
                "--disable-slash-commands", "--settings", Self.agyDenials,
            ], AgyEvent.question(whole))
        case .ollama:
            (["run", model ?? "", "--hidethinking", "--nowordwrap"], whole)
        }
    }

    /// The status with which Gemini CLI ends when it has no account. Its text only names a file and variables.
    private static let geminiSignedOut: Int32 = 41

    /// Antigravity has no switch for its tools. What is denied here wins over its modes and what the user allows.
    private static let agyDenials = """
    {"permissions":{"deny":["command(*)","read_file(*)","write_file(*)","read_url(*)","execute_url(*)",\
    "download_url(*)","mcp(*)"]}}
    """

    enum Failure: Error, Equatable {
        case noModel
        case signedOut
        case noAnswer
        case tooSlow
        case refused(String)

        func message(from assistant: CommandAssistant) -> String {
            switch self {
            case .noModel: "Ollama has no model yet. Get one with \"ollama pull\"."
            case .signedOut: "\(assistant.title) is not signed in. Run \"\(assistant.rawValue)\" once to do that."
            case .noAnswer: "\(assistant.title) knows no command for this."
            case .tooSlow: "\(assistant.title) did not answer in time."
            case let .refused(reason):
                reason.isEmpty ? "\(assistant.title) ended without an answer." : "\(assistant.title): \(reason)"
            }
        }
    }

    /// The one that the settings name, or the first one that is there.
    static func find(_ choice: AppSettings.Assistant, in path: String) -> (assistant: Self, program: URL)? {
        guard choice != .off else { return nil }
        for assistant in allCases where choice == .automatic || assistant.rawValue == choice.rawValue {
            if let program = LocalCommand.find(assistant.rawValue, in: path) { return (assistant, program) }
        }
        return nil
    }

    func answer(
        to question: String, program: URL, environment: [String: String], timeout: Duration = .seconds(60)
    ) async throws(Failure) -> Suggestion {
        let environment = Self.cleaned(environment)
        do {
            var model: String?
            if self == .ollama {
                // The model that is loaded answers first.
                for list in ["ps", "list"] where model == nil {
                    let result = try await LocalCommand.run(
                        program, [list], environment: environment, timeout: .seconds(10)
                    )
                    model = Self.firstModel(in: result.output)
                }
                guard model != nil else { throw Failure.noModel }
            }
            let (arguments, input) = call(question, model: model)
            let result = try await LocalCommand.run(
                program, arguments, input: input, environment: environment, timeout: timeout
            )
            if self == .gemini, result.status == Self.geminiSignedOut { throw Failure.signedOut }
            let output = self == .agy ? try Self.agyResponse(in: result) : result.output
            guard result.status == 0 else {
                throw Failure.refused(Self.reason(in: result.errors) ?? Self.reason(in: output) ?? "")
            }
            guard let suggestion = Suggestion(output) else { throw Failure.noAnswer }
            return suggestion
        } catch let failure as Failure {
            throw failure
        } catch LocalCommand.Failure.tooSlow {
            throw .tooSlow
        } catch let LocalCommand.Failure.noStart(reason) {
            throw .refused(reason)
        } catch {
            throw .noAnswer
        }
    }

    /// The text of the answer, without the events around it.
    private static func agyResponse(in result: LocalCommand.Result) throws(Failure) -> String {
        let end = AgyEvent.result(in: result.output)
        if result.status == 0, end?.status == "SUCCESS" { return end?.response ?? "" }
        let reason = end?.error.flatMap(reason) ?? reason(in: result.errors) ?? ""
        let said = result.errors + result.output
        throw said.localizedCaseInsensitiveContains("authentication required") ? .signedOut : .refused(reason)
    }

    /// Without what ties a program to the terminal, so that its hooks do not report to the app, and without what a
    /// running Claude Code leaves for the programs it starts.
    static func cleaned(_ environment: [String: String]) -> [String: String] {
        environment.filter { name, _ in
            !name.hasPrefix("TERMINAL_") && !["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"].contains(name)
        }
    }

    /// The first name in a table of Ollama, below its heading.
    static func firstModel(in table: String) -> String? {
        table.split(separator: "\n").dropFirst().first?.split(separator: " ").first.map(String.init)
    }

    /// The first line that says something, short enough for a hint.
    static func reason(in text: String) -> String? {
        text.withoutEscapes.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.contains(where: \.isLetter) }
            .map { $0.count > 200 ? $0.prefix(199) + "…" : $0 }
    }
}

/// One line of what Antigravity CLI reads and prints with "stream-json".
private nonisolated struct AgyEvent: Decodable {
    struct Result: Decodable {
        let status: String?
        let response: String?
        let error: String?
    }

    let result: Result?

    static func question(_ text: String) -> String {
        let event: [String: Any] = ["event": "user", "message": ["content": text]]
        let data = (try? JSONSerialization.data(withJSONObject: event, options: .sortedKeys)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// How the question ended.
    static func result(in output: String) -> Result? {
        output.split(whereSeparator: \.isNewline).reversed().lazy
            .compactMap { try? JSONDecoder().decode(Self.self, from: Data($0.utf8)).result }
            .first
    }
}

/// A command that an assistant wrote.
nonisolated struct Suggestion: Equatable, Sendable {
    let command: String
    let explanation: String

    init(command: String, explanation: String) {
        self.command = command
        self.explanation = explanation
    }

    /// Reads the two lines. Models sometimes add a code fence, a prompt character or backticks.
    init?(_ answer: String) {
        let lines = answer.withoutEscapes.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
        guard var command = lines.first else { return nil }
        if command.hasPrefix("$ ") { command.removeFirst(2) }
        if command.count > 2, command.hasPrefix("`"), command.hasSuffix("`"), command.filter({ $0 == "`" }).count == 2 {
            command = String(command.dropFirst().dropLast())
        }
        // Everything but plain text would act as a key in the line.
        command.unicodeScalars.removeAll { $0.properties.generalCategory == .control }
        command = command.trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty, command.lowercased().trimmingCharacters(in: .punctuationCharacters) != "none" else {
            return nil
        }
        self.command = command
        explanation = lines.dropFirst().joined(separator: " ").filter { $0 != "`" }
    }
}

/// What an assistant learns about the place where the question was asked.
nonisolated struct QuestionContext: Sendable {
    let shell: ShellKind
    let folder: String

    /// Files whose name alone says how to build, run and test a project.
    private static let telling = [
        ".git", "package.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "package-lock.json", "Package.swift",
        "Cargo.toml", "go.mod", "pyproject.toml", "uv.lock", "requirements.txt", "Gemfile", "composer.json", "pom.xml",
        "build.gradle", "build.gradle.kts", "CMakeLists.txt", "Makefile", "justfile", "Dockerfile", "compose.yaml",
        "docker-compose.yml", "wrangler.jsonc", "wrangler.toml", "main.tf",
    ]

    private var text: String {
        let there = Self.telling.filter { FileManager.default.fileExists(atPath: folder + "/" + $0) }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return """
        System: macOS \(version.majorVersion)
        Shell: \(shell.rawValue)
        Folder: \((folder as NSString).abbreviatingWithTildeInPath)

        """ + (there.isEmpty ? "" : "It contains: \(there.joined(separator: ", "))\n")
    }

    func question(_ question: String) -> String {
        text + "Question: \(question)"
    }

    func fix(_ record: CommandRecord, output: String?) -> String {
        text + """
        This command ended with status \(record.exitCode ?? 1):
        \(record.command)

        """ + (output.map { "The end of its output:\n\(CommandOutput.end(of: $0))\n" } ?? "")
            + "Question: which command do I need instead, or to solve the problem?"
    }
}

nonisolated extension String {
    /// Without the sequences that color text or move the cursor.
    var withoutEscapes: String {
        replacing(/\u{1B}(?:\[[0-?]*[ -\/]*[@-~]|\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\)|[()][A-Z0-9]|[=>])/, with: "")
    }
}
