import AppKit
import Foundation
import Testing
@testable import TerminalPrototype

/// A folder with programs that answer like the agents, so that no test asks a real one.
struct FakeAgents {
    let folder: URL

    init(_ programs: [String: String]) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, script) in programs {
            let file = folder.appending(path: name)
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
    }

    var path: String { folder.path + ":/usr/bin:/bin" }

    func services(_ choice: AppSettings.Assistant = .automatic) -> ShellServices {
        let settings = AppSettings()
        settings.assistant = choice
        let services = ShellServices(settings: settings)
        services.shellStarted(path: path, history: "")
        return services
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }
}

struct SuggestionTests {
    @Test func theTwoLinesAreRead() {
        #expect(Suggestion("ls -lS | head\nLists the largest files.\n")
            == Suggestion(command: "ls -lS | head", explanation: "Lists the largest files."))
        #expect(Suggestion("```sh\n$ git status\n```\nShows what changed.")
            == Suggestion(command: "git status", explanation: "Shows what changed."))
        #expect(Suggestion("`pwd`")?.command == "pwd")
        #expect(Suggestion("pwd\nThe same as `echo $PWD`.")?.explanation == "The same as echo $PWD.")
        #expect(Suggestion("echo `date` `whoami`")?.command == "echo `date` `whoami`")
        #expect(Suggestion("\u{1B}[1mls\u{1B}[0m\u{07}\t-l")?.command == "ls-l", "no control characters")
        #expect(Suggestion("none") == nil)
        #expect(Suggestion("None.\nNo command does that.") == nil)
        #expect(Suggestion("\n \n") == nil)
    }

    @Test func tablesOfOllamaAreRead() {
        let table = "NAME             ID              SIZE      MODIFIED\ngemma4:latest    c6eb396dbd59    9.6 GB    2 days ago\n"
        #expect(CommandAssistant.firstModel(in: table) == "gemma4:latest")
        #expect(CommandAssistant.firstModel(in: "NAME    ID    SIZE    MODIFIED\n") == nil)
    }
}

struct CommandOutputTests {
    @Test func theOutputStandsBetweenTheCommandAndTheNextPrompt() {
        let screen = "~ ❯ ls\none\n~ ❯ make all\nbuilding\n\nerror: no rule\n~ ❯ \n\n"
        #expect(CommandOutput.last(in: screen, prompt: "~ ❯ ", command: "make all", isAtPrompt: true)
            == "building\n\nerror: no rule")
        #expect(CommandOutput.last(in: "~ ❯ make all\nbuilding", prompt: "~ ❯ ", command: "make all", isAtPrompt: false)
            == "building")
        #expect(CommandOutput.last(in: "~ ❯ true\n~ ❯ ", prompt: "~ ❯ ", command: "true", isAtPrompt: true) == "")
        #expect(CommandOutput.last(in: "~ ❯ ", prompt: "~ ❯ ", command: "gone", isAtPrompt: true) == nil)
    }

    @Test func colorsOfThePromptDoNotMatter() {
        #expect(CommandOutput.last(
            in: "~ $ gti\nzsh: command not found: gti\n~ $", prompt: "\u{1B}[32m~\u{1B}[0m $ ", command: "gti", isAtPrompt: true
        ) == "zsh: command not found: gti")
    }

    /// A theme can compute its prompt at every line, so the shell does not know the text.
    @Test func aPromptThatTheShellCannotTellIsRecognizedByItsSign() {
        let screen = "~/app main\n❯ gti\nzsh: command not found: gti\n\n~/app main\n❯"
        #expect(CommandOutput.last(in: screen, prompt: "$(starship prompt)", command: "gti", isAtPrompt: true)
            == "zsh: command not found: gti")
    }

    /// So does fish, to point at the mistake.
    @Test(arguments: ["~ > ", "$(starship prompt)"])
    func aMessageCanRepeatTheCommand(prompt: String) {
        let message = "fish: Unknown command: gti\nfish: \ntrue | gti | cat\n       ^~^"
        let screen = "~ > true | gti | cat\n\(message)\n~ > "
        #expect(CommandOutput.last(in: screen, prompt: prompt, command: "true | gti | cat", isAtPrompt: true) == message)
        #expect(CommandOutput.last(in: "ls\none\n", prompt: "", command: "ls", isAtPrompt: false) == "one")
    }

    @Test func aCommandWithSeveralLinesIsSkippedWhole() {
        #expect(CommandOutput.last(
            in: "$ for i in 1; do\n> echo $i\n> done\n1\n$ ", prompt: "$ ", command: "for i in 1; do\necho $i\ndone",
            isAtPrompt: true
        ) == "1")
    }

    @Test(arguments: [
        ("~ ❯ ls\none\n~ ❯ make all\nbuilding\n", "error: no rule", "make all"),
        ("~ ❯ make all      12:30\nbuilding\n", "error: no rule", "make all"),
        ("~/app main\n❯ make all\nbuilding\n", "error: no rule", "make all"),
        ("~ ❯ make all\nbuilding\n", "~ ❯ ls", nil),
        ("~ ❯ make all\nbuilding\n", "~ ❯", nil),
        ("~ ❯ make all\n~ ❯  secret\nbuilding\n", "more", nil),
        ("~/app main\n❯ make all\nbuilding\n~/app main\n❯  secret\nhidden\n", "more", nil),
        ("~/app main\n❯ make all\nbuilding\n", "❯", nil),
        ("app $ make all\nbuilding\n secapp $  secret\nhidden\n", "more", nil),
        ("app $ make all\nbuilding app $ 5\n", "more", "make all"),
        ("~ ❯ make all\n+ ls\n- ls\n", "more", "make all"),
        ("Restored\nold output\n", "more", nil),
        ("", "more", nil),
    ] as [(String, String, String?)])
    func theCommandAboveIsFound(text: String, next: String, command: String?) {
        #expect(CommandOutput.command(
            above: text, next: ["", next], prompts: ["~ ❯", "", "$(starship prompt)"], commands: ["ls", "make all"]
        ) == command)
    }

    @Test func onlyTheEndOfALongOutputIsAsked() {
        let output = (1 ... 500).map(String.init).joined(separator: "\n")
        #expect(CommandOutput.end(of: output, lines: 3) == "498\n499\n500")
        #expect(CommandOutput.end(of: output, lines: 500, characters: 7) == "499\n500")
    }
}

struct CommandAssistantTests {
    private func answer(
        _ assistant: CommandAssistant, _ script: String, timeout: Duration = .seconds(10),
        environment: [String: String] = ["PATH": "/usr/bin:/bin"]
    ) async throws -> Suggestion {
        let agents = try FakeAgents([assistant.rawValue: script])
        defer { agents.remove() }
        return try await assistant.answer(
            to: "Question: where am I?", program: agents.folder.appending(path: assistant.rawValue),
            environment: environment, timeout: timeout
        )
    }

    @Test(arguments: [CommandAssistant.claude, .codex, .gemini])
    func theQuestionArrivesOnTheInput(assistant: CommandAssistant) async throws {
        let suggestion = try await answer(assistant, #"echo pwd; grep "^Question""#)
        #expect(suggestion == Suggestion(command: "pwd", explanation: "Question: where am I?"))
    }

    @Test func ollamaAnswersWithTheModelThatIsThere() async throws {
        let script = """
        case "$1" in
            ps) echo "NAME  ID  SIZE" ;;
            list) echo "NAME  ID  SIZE"; echo "small:latest  1  1 GB" ;;
            run) echo "pwd"; echo "$2" ;;
        esac
        """
        #expect(try await answer(.ollama, script).explanation == "small:latest")
        await #expect(throws: CommandAssistant.Failure.noModel) { try await answer(.ollama, "echo NAME") }
    }

    /// It gets the question as an event, and its answer stands in the last one.
    @Test func antigravityAnswersInEvents() async throws {
        let script = #"""
        read -r event
        case "$event" in *'"event":"user"'*"where am I?"*) ;; *) exit 1 ;; esac
        case "$*" in *"where am I?"*) exit 1 ;; *'"deny":["command(*)"'*) ;; *) exit 1 ;; esac
        echo '{"event":"init","init":{"model":"m"}}'
        printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"pwd\nShows the folder."}}'
        """#
        #expect(try await answer(.agy, script) == Suggestion(command: "pwd", explanation: "Shows the folder."))
        await #expect(throws: CommandAssistant.Failure.noAnswer) {
            try await answer(.agy, #"echo '{"event":"result","result":{"status":"SUCCESS","response":"none"}}'"#)
        }
    }

    @Test func aFailureOfAntigravityIsShown() async throws {
        await #expect(throws: CommandAssistant.Failure.signedOut) {
            try await answer(.agy, "echo 'Error: authentication required' >&2; exit 1")
        }
        await #expect(throws: CommandAssistant.Failure.refused("Quota is used up")) {
            try await answer(
                .agy, #"echo '{"event":"result","result":{"status":"ERROR","response":"","error":"Quota is used up"}}'"#
            )
        }
        await #expect(throws: CommandAssistant.Failure.refused("unknown flag")) {
            try await answer(.agy, "echo 'unknown flag' >&2; exit 2")
        }
        #expect(CommandAssistant.Failure.signedOut.message(from: .agy)
            == "Antigravity is not signed in. Run \"agy\" once to do that.")
    }

    @Test func theReasonOfAFailureIsShown() async throws {
        await #expect(throws: CommandAssistant.Failure.refused("Not signed in")) {
            try await answer(.codex, "echo; echo 'Not signed in' >&2; exit 1")
        }
        await #expect(throws: CommandAssistant.Failure.signedOut) {
            try await answer(.gemini, "echo 'Please set an Auth method in your settings.json' >&2; exit 41")
        }
        await #expect(throws: CommandAssistant.Failure.refused("Please run /login")) {
            try await answer(.claude, "echo 'Please run /login'; exit 1")
        }
        await #expect(throws: CommandAssistant.Failure.noAnswer) { try await answer(.claude, "echo none") }
        await #expect(throws: CommandAssistant.Failure.tooSlow) {
            try await answer(.claude, "exec sleep 20", timeout: .milliseconds(300))
        }
    }

    @Test func theAgentDoesNotReportToTheApp() async throws {
        let suggestion = try await answer(
            .claude, #"echo pwd; echo "$KEY/$TERMINAL_PANE/$CLAUDECODE/""#,
            environment: ["PATH": "/usr/bin:/bin", "KEY": "k", "TERMINAL_PANE": "p", "CLAUDECODE": "1"]
        )
        #expect(suggestion.explanation == "k///")
    }

    @Test func theFirstAgentThatIsThereAnswers() throws {
        let agents = try FakeAgents(["gemini": "", "ollama": ""])
        defer { agents.remove() }
        #expect(CommandAssistant.find(.automatic, in: agents.path)?.assistant == .gemini)
        #expect(CommandAssistant.find(.ollama, in: agents.path)?.assistant == .ollama)
        #expect(CommandAssistant.find(.claude, in: agents.path) == nil)
        #expect(CommandAssistant.find(.off, in: agents.path) == nil)
    }

    @Test(arguments: CommandAssistant.allCases)
    func everyAgentCanBeChosen(assistant: CommandAssistant) throws {
        let agents = try FakeAgents([assistant.rawValue: ""])
        defer { agents.remove() }
        let choice = try #require(AppSettings.Assistant(rawValue: assistant.rawValue))
        #expect(CommandAssistant.find(choice, in: agents.path)?.assistant == assistant)
    }
}

struct CommandQuestionTests {
    private func wait(_ question: CommandQuestion, for state: CommandQuestion.State) async throws {
        for _ in 0 ..< 200 where question.state != state { try await Task.sleep(for: .milliseconds(25)) }
        #expect(question.state == state)
    }

    @Test func theAnswerGoesIntoTheLine() async throws {
        let agents = try FakeAgents(["claude": "echo pwd; echo Shows the folder."])
        defer { agents.remove() }
        var edits: [ShellEdit] = []
        let question = CommandQuestion(services: agents.services()) { edits.append($0) }
        question.lineChanged(to: ShellLine(id: 3, text: "# where", cursor: 7))
        #expect(question.state == .offered("Claude"))
        question.ask("where", line: 3, environment: [:])
        #expect(question.state == .waiting("Claude"))
        for _ in 0 ..< 200 where edits.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        #expect(edits == [.set("pwd", line: 3)])
        question.lineChanged(to: ShellLine(id: 4, text: "pwd", cursor: 3))
        #expect(question.state == .answered("Shows the folder."))
        question.lineChanged(to: ShellLine(id: 5, text: "pwd -", cursor: 5))
        #expect(question.state == .none)
    }

    @Test func goingOnWithTheLineStopsTheQuestion() async throws {
        let agents = try FakeAgents(["claude": "exec sleep 5"])
        defer { agents.remove() }
        var edits: [ShellEdit] = []
        let question = CommandQuestion(services: agents.services()) { edits.append($0) }
        question.lineChanged(to: ShellLine(id: 1, text: "# a", cursor: 3))
        question.ask("a", line: 1, environment: [:])
        question.lineChanged(to: ShellLine(id: 2, text: "# ab", cursor: 4))
        #expect(question.state == .offered("Claude"))
        question.ask("ab", line: 2, environment: [:])
        #expect(question.escape())
        #expect(question.state == .none)
        #expect(!question.escape(), "the key belongs to the shell again")
        #expect(edits.isEmpty)
    }

    @Test func withoutAnAgentTheLineIsLeftAlone() throws {
        let agents = try FakeAgents([:])
        defer { agents.remove() }
        let question = CommandQuestion(services: agents.services()) { _ in }
        question.lineChanged(to: ShellLine(id: 1, text: "# a", cursor: 3))
        #expect(question.state == .none)
        question.ask("a", line: 1, environment: [:])
        guard case .failed = question.state else {
            Issue.record("no reason")
            return
        }
    }
}

/// From the keys to the answer in the line of a real zsh.
@Suite(.serialized)
struct ShellQuestionTests {
    private func start(_ agents: FakeAgents) async throws -> PaneHarness {
        let services = agents.services()
        let harness = try await PaneHarness(services: services)
        harness.type("PS1='> '; unsetopt interactivecomments")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.isAtPrompt }
        // The shell has reported the PATH of the user, with the real agents in it.
        services.shellStarted(path: agents.path, history: "")
        return harness
    }

    @Test(arguments: [PaneHarness.Key.tab, .return])
    func aQuestionBecomesACommandThatDoesNotRun(key: PaneHarness.Key) async throws {
        let agents = try FakeAgents(["claude": #"echo "echo it\'s \"done\""; echo Says so."#])
        defer { agents.remove() }
        let harness = try await start(agents)
        defer { harness.close() }
        harness.type("# say that it's done")
        try await harness.wait { harness.pane.shell.question.state == .offered("Claude") }
        try await harness.wait { harness.pane.shell.line == "# say that it's done" }
        harness.press(key)
        try await harness.wait { harness.pane.shell.question.state == .answered("Says so.") }
        #expect(harness.pane.shell.line == #"echo it\'s "done""#)
        #expect(harness.pane.shell.isAtPrompt)
        #expect(!harness.pane.shell.menu.isOpen)
        harness.press(.return)
        try await harness.wait {
            harness.pane.shell.last?.record.command == #"echo it\'s "done""# && harness.pane.shell.isAtPrompt
        }
        #expect(harness.pane.shell.lastOutput == "it's done")
    }

    @Test func aFailedCommandIsFixed() async throws {
        // Answers only if the command, its status and its output are in the question.
        let agents = try FakeAgents(["claude": """
        question=$(cat)
        case "$question" in *"status 3"*"echo broken; (exit 3)"*"broken"*) echo "echo fixed"; echo Repairs it. ;; esac
        """])
        defer { agents.remove() }
        let harness = try await start(agents)
        defer { harness.close() }
        #expect(!harness.pane.shell.canFix)
        harness.type("echo broken; (exit 3)")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.canFix }
        #expect(harness.pane.shell.lastOutput == "broken")
        harness.pane.shell.fixLast()
        try await harness.wait { harness.pane.shell.question.state == .answered("Repairs it.") }
        #expect(harness.pane.shell.line == "echo fixed")
    }

    @Test func aMistypedProgramIsCorrectedWithoutAnAgent() async throws {
        // Only a stand-in for a program, which says so if somebody asks it.
        let agents = try FakeAgents(["frobnicate": "echo ran"])
        defer { agents.remove() }
        let harness = try await start(agents)
        defer { harness.close() }
        harness.type("true | frobnciate --all")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.canFix }
        harness.pane.shell.fixLast()
        let hint = "There is no program \"frobnciate\". This runs \"frobnicate\"."
        try await harness.wait { harness.pane.shell.question.state == .answered(hint) }
        #expect(harness.pane.shell.line == "true | frobnicate --all")

        harness.press(.return)
        try await harness.wait {
            harness.pane.shell.last?.record.command == "true | frobnicate --all" && harness.pane.shell.isAtPrompt
        }
        harness.type("qqqqqqqqq")
        harness.press(.return)
        try await harness.wait {
            harness.pane.shell.last?.record.command == "qqqqqqqqq" && harness.pane.shell.isAtPrompt
        }
        #expect(!harness.pane.shell.canFix, "nothing is near and nobody is there to ask")
    }

    @Test func theMenuStartsAQuestionWithWhatIsTyped() async throws {
        let agents = try FakeAgents(["claude": ""])
        defer { agents.remove() }
        let harness = try await start(agents)
        defer { harness.close() }
        harness.type("list files")
        try await harness.wait { harness.pane.shell.line == "list files" }
        harness.pane.shell.startQuestion()
        try await harness.wait { harness.pane.shell.line == "# list files" }
        #expect(harness.pane.shell.question.state == .offered("Claude"))
    }
}
