import Foundation
import Testing
@testable import TerminalPrototype

/// The shells that tell their line only when the app asks: fish, and a bash that is newer than the one of macOS. They
/// come from Homebrew, so the tests run where they are. A home folder of its own keeps the user's files and history out.
@Suite(.serialized)
struct OtherShellTests {
    nonisolated enum Shell: String, CaseIterable, CustomTestStringConvertible {
        case fish, bash

        var program: String { "/opt/homebrew/bin/\(rawValue)" }
        var testDescription: String { rawValue }

        static var installed: [Shell] {
            allCases.filter { FileManager.default.isExecutableFile(atPath: $0.program) }
        }

        /// The startup file with the prompt, a function and completions that only the user has.
        var startup: (path: String, text: String) {
            switch self {
            case .fish:
                (".config/fish/config.fish", """
                set -gx FROM_PROFILE yes
                set -g fish_greeting
                function fish_prompt; echo -n (path basename $PWD)' > '; end
                function deploy; echo deploying $argv; end
                complete -c deploy -f -a staging -d 'The test system'
                complete -c deploy -f -a production
                """)
            case .bash:
                (".bash_profile", """
                export FROM_PROFILE=yes
                PS1='\\W $ '
                deploy() { echo "deploying $*"; }
                complete -W "staging production" deploy
                """)
            }
        }
    }

    private static func makeHome(for shell: Shell) throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "terminal-shell-\(UUID().uuidString)")
        for path in ["fruit/apples/red ones", "fruit/apples/green", "fruit/pears", ".config/fish"] {
            try FileManager.default.createDirectory(
                at: home.appending(path: path), withIntermediateDirectories: true
            )
        }
        try Data(shell.startup.text.utf8).write(to: home.appending(path: shell.startup.path))
        return home
    }

    private static func harness(
        _ shell: Shell, home: URL, start: StartCommand? = nil, restarting: URL? = nil,
        services: ShellServices = ShellServices()
    ) async throws -> PaneHarness {
        // The login program, which starts every shell, sets the home folder of the user again.
        let program = home.appending(path: shell.rawValue)
        try Data("#!/bin/sh\nunset XDG_CONFIG_HOME XDG_DATA_HOME\nHOME='\(home.path)' exec \(shell.program) \"$@\"\n".utf8)
            .write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let harness = try await PaneHarness(
            directory: home.appending(path: "fruit").path, start: start, restarting: restarting, services: services,
            shell: program.path
        )
        if start == nil, restarting == nil { try await harness.wait { harness.pane.shell.takesLines } }
        return harness
    }

    private func labels(_ harness: PaneHarness) -> [String] { harness.pane.shell.menu.completions.map(\.label) }

    @Test(arguments: Shell.installed)
    func theAppKnowsWhatWasPasted(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        harness.type("cat ")
        try await harness.wait { harness.pane.shell.line == "cat " }
        harness.pane.shell.changesWithoutKey()
        harness.paste("'a&b.txt'")
        try await harness.wait { harness.pane.shell.line == "cat 'a&b.txt'" }
    }

    @Test(arguments: Shell.installed)
    func itStartsWithTheFilesOfTheUserAndTheFunctionsOfTheApp(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        let output = try await harness.output(
            of: #"echo $FROM_PROFILE; type -t claude; type -t ssh; env | grep -c "^ZDOTDIR\|^TERMINAL_OUTPUT";"#
        )
        #expect(output == "yes\nfunction\nfunction\n0")
    }

    @Test(arguments: Shell.installed)
    func theCommandStaysInViewWhileItsOutputIsScrolled(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        let scroll = { harness.pane.session.display.scroll }
        // By default, only fish keeps commands with a space in front out of the history, and out of the app.
        harness.type("set HISTCONTROL ignorespace; HISTCONTROL=ignorespace true")
        if shell == .bash { harness.type("; HISTCONTROL=ignorespace") }
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.takesLines }
        harness.type("seq 1 300")
        harness.press(.return)
        try await harness.wait { scroll().total > 300 && harness.pane.shell.takesLines }
        harness.type(" seq 1001 1300")
        harness.press(.return)
        try await harness.wait { scroll().total > 600 && harness.pane.shell.takesLines }
        #expect(harness.pane.session.text.contains(" seq 1001 1300\n1001\n"), "Skein itself prints nothing")

        let pinned = PinnedCommand(pane: harness.pane)
        harness.pane.session.scroll(toRow: 150)
        try await harness.wait { pinned.command == "seq 1 300" }
        harness.pane.session.scroll(toRow: 450)
        try await harness.wait { scroll().offset == 450 && pinned.command == nil }
        harness.pane.session.scroll(toRow: 150)
        try await harness.wait { pinned.command == "seq 1 300" }
        pinned.goToCommand()
        try await harness.wait { pinned.command == nil && scroll().offset < 20 }
    }

    @Test(arguments: Shell.installed)
    func theTextStaysWhereItIsWhenACommandEnds(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        let session = harness.pane.session
        harness.type("seq 1 300; sleep 1; seq 301 310")
        harness.press(.return)
        try await harness.wait { session.display.scroll.total > 300 }
        session.scroll(toRow: 150)
        try await harness.wait { session.display.scroll.offset == 150 }
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.takesLines }
        try await Task.sleep(for: .milliseconds(500))
        #expect(session.display.scroll.offset == 150)
    }

    @Test(arguments: Shell.installed)
    func aMistypedProgramIsCorrected(shell: Shell) async throws {
        let agents = try FakeAgents(["frobnicate": ""])
        defer { agents.remove() }
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let services = agents.services(.off)
        let harness = try await Self.harness(shell, home: home, services: services)
        defer { harness.close() }
        // The shell has reported the PATH of the user, without the stand-in.
        services.shellStarted(path: agents.path, history: "")
        harness.type("frobnciate --all")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.canFix }
        harness.pane.shell.fixLast()
        let hint = "There is no program \"frobnciate\". This runs \"frobnicate\"."
        try await harness.wait { harness.pane.shell.question.state == .answered(hint) }
        #expect(harness.pane.shell.line == "frobnicate --all")

        harness.press(.return)
        try await harness.wait {
            harness.pane.shell.last?.record.command == "frobnicate --all" && harness.pane.shell.takesLines
        }
        #expect(!harness.pane.shell.canFix, "the stand-in is a program for the app")

        // The status is the one of the last program, which is there.
        harness.type("true | frobnciate | cat")
        harness.press(.return)
        try await harness.wait {
            harness.pane.shell.last?.record.command == "true | frobnciate | cat" && harness.pane.shell.canFix
        }
        harness.pane.shell.fixLast()
        try await harness.wait { harness.pane.shell.line == "true | frobnicate | cat" }
    }

    /// The files of gh, glab, kubectl and others keep one answer until the next completion, which only works while fish
    /// has each of their rules once and in order. The rules of the user can need functions of theirs.
    @Test(.enabled(if: Shell.installed.contains(.fish)))
    func fishKeepsTheRulesOfAProgramInOrder() async throws {
        let home = try Self.makeHome(for: .fish)
        defer { try? FileManager.default.removeItem(at: home) }
        func rules(_ name: String, _ first: String, _ second: String) -> String {
            """
            function __\(name)_prepare
                set -q __\(name)_results; and return 0
                set -g __\(name)_results \(first)
                test (count (commandline -opc)) -gt 1; and set -g __\(name)_results \(second)
                return 0
            end
            function __\(name)_clear; set -e __\(name)_results; return 1; end
            complete --do-complete "\(name) " >/dev/null 2>&1
            complete -c \(name) -e
            complete -c \(name) -n __\(name)_clear
            complete -c \(name) -f -n __\(name)_prepare -a '$__\(name)_results'

            """
        }
        let folder = home.appending(path: ".config/fish/completions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(rules("ghx", "pull issue", "checkout merge").utf8).write(to: folder.appending(path: "ghx.fish"))
        let startup = home.appending(path: Shell.fish.startup.path)
        // fish only loads the file of a command that it knows.
        let own = "function ghx; end\nfunction kubex; end\n" + rules("kubex", "get apply", "pods nodes")
        try Data((Shell.fish.startup.text + "\n" + own).utf8).write(to: startup)

        let harness = try await Self.harness(.fish, home: home)
        defer { harness.close() }
        harness.type("ghx ")
        try await harness.wait { Set(labels(harness)) == ["pull", "issue"] }
        harness.type("pull ")
        try await harness.wait { Set(labels(harness)) == ["checkout", "merge"] }
        for _ in 0 ..< "ghx pull ".count { harness.press(.backspace) }
        try await harness.wait { harness.pane.shell.line.isEmpty }
        harness.type("kubex ")
        try await harness.wait { Set(labels(harness)) == ["get", "apply"] }
        harness.type("get ")
        try await harness.wait { Set(labels(harness)) == ["pods", "nodes"] }
    }

    /// The function of Skein only adds something to claude, and the completions of fish end after its first word.
    @Test(.enabled(if: Shell.installed.contains(.fish)))
    func fishAsksClaudeForWhatItDoesNotKnow() async throws {
        let agents = try FakeAgents(["claude": """
        case "$*" in
            "mcp --help") printf 'Commands:\\n  add      Add a server\\n  remove   Remove a server\\n' ;;
            --help) printf 'Commands:\\n  mcp      Manage servers\\n' ;;
        esac
        """])
        defer { agents.remove() }
        let home = try Self.makeHome(for: .fish)
        defer { try? FileManager.default.removeItem(at: home) }
        let own = "\nset -gx PATH '\(agents.path)' $PATH\ncomplete -c claude -f -n __fish_use_subcommand -a mcp\n"
        try Data((Shell.fish.startup.text + own).utf8).write(to: home.appending(path: Shell.fish.startup.path))
        let harness = try await Self.harness(.fish, home: home)
        defer { harness.close() }
        harness.type("claude mcp ")
        try await harness.wait { Set(labels(harness)).isSuperset(of: ["add", "remove"]) }
    }

    /// Without the package bash-completion nothing else loads the files that Homebrew brings along.
    @Test(.enabled(if: Shell.installed.contains(.bash)))
    func bashFindsTheFilesOfHomebrewAndVariables() async throws {
        let home = try Self.makeHome(for: .bash)
        defer { try? FileManager.default.removeItem(at: home) }
        let files = home.appending(path: "brew/etc/bash_completion.d")
        let programs = home.appending(path: "bin")
        for folder in [files, programs] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("complete -W 'peel slice' fruiter\n".utf8).write(to: files.appending(path: "fruiter"))
        try Data("complete -W 'mash press' juicer\n".utf8).write(to: files.appending(path: "kitchen-tools"))
        try Data("# asks fridge __complete\n_missing_function\n".utf8).write(to: files.appending(path: "fridge"))
        #expect(FileManager.default.createFile(
            atPath: programs.appending(path: "fridge").path,
            contents: Data("#!/bin/sh\nprintf 'open\\tLook inside\\n:4\\n'\n".utf8), attributes: [.posixPermissions: 0o755]
        ))
        let own = """

        export HOMEBREW_PREFIX='\(home.path)/brew' PATH='\(programs.path)':"$PATH"
        FRUIT_KIND=apple FRUIT_SIZE=2 _FRUIT_HIDDEN=1
        """
        try Data((Shell.bash.startup.text + own).utf8).write(to: home.appending(path: Shell.bash.startup.path))

        let harness = try await Self.harness(.bash, home: home)
        defer { harness.close() }
        for (line, expected) in [
            ("fruiter ", ["peel", "slice"]), ("juicer ", ["mash", "press"]), ("fridge ", ["open"]),
            ("kill -SIGUSR", ["-SIGUSR1", "-SIGUSR2"]), ("echo $FRUIT_", ["$FRUIT_KIND", "$FRUIT_SIZE"]),
            ("echo \"$_FRUIT_", ["$_FRUIT_HIDDEN"]),
        ] {
            harness.type(line)
            try await harness.wait { harness.pane.shell.line == line && Set(labels(harness)) == Set(expected) }
            for _ in line { harness.press(.backspace) }
            try await harness.wait { harness.pane.shell.line.isEmpty }
        }
    }

    @Test(arguments: Shell.installed)
    func foldersAreOfferedWhileTypingAndTabTakesThem(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        harness.type("cd ")
        try await harness.wait { labels(harness) == ["apples", "pears"] }
        harness.type("ap")
        try await harness.wait { labels(harness) == ["apples"] }
        harness.press(.tab)
        try await harness.wait { Set(labels(harness)) == ["green", "red ones"] }
        harness.press(.down)
        harness.press(.down)
        #expect(harness.pane.shell.menu.selected == 1)
        harness.press(.return)
        try await harness.wait { harness.pane.session.text.contains(#"cd apples/red\ ones/"#) }
        harness.press(.return)
        try await harness.wait { harness.pane.directory.hasSuffix("apples/red ones") }
        #expect(!harness.pane.shell.menu.isOpen)
    }

    @Test(arguments: Shell.installed)
    func aClickMovesTheCursorInTheLine(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        let measured = try await Self.harness(shell, home: home)
        let grid = try await measured.grid()
        measured.close()
        // At the first prompt.
        harness.type("echo first second")
        try await harness.wait { harness.pane.shell.line == "echo first second" }
        try await harness.click(on: "second", grid: grid)
        harness.type("X")
        try await harness.wait { harness.pane.shell.line == "echo first Xsecond" }
        harness.press("u", keyCode: 32, .control)
        harness.press("k", keyCode: 40, .control)
        harness.type("cd ")
        try await harness.wait { labels(harness) == ["apples", "pears"] }
        try await harness.click(on: "cd", grid: grid)
        #expect(!harness.pane.shell.menu.isOpen)
    }

    @Test(arguments: Shell.installed)
    func theCompletionsOfTheUserAreThere(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = AppSettings()
        settings.completesWhileTyping = false
        let harness = try await Self.harness(shell, home: home, services: ShellServices(settings: settings))
        defer { harness.close() }
        harness.type("depl")
        try await harness.wait { harness.pane.shell.line == "depl" }
        #expect(!harness.pane.shell.menu.isOpen)
        harness.press(.tab)
        try await harness.wait { harness.pane.shell.line == "deploy " }
        harness.press(.tab)
        try await harness.wait { Set(labels(harness)) == ["production", "staging"] }
        harness.type("st")
        try await harness.wait { labels(harness) == ["staging"] }
        harness.press(.tab)
        try await harness.wait { harness.pane.shell.line == "deploy staging " }
        harness.press(.return)
        // The shell reports the prompt a moment before it draws it.
        try await harness.wait { harness.pane.shell.lastOutput == "deploying staging" }
    }

    @Test(arguments: Shell.installed)
    func aTurnedOffMenuLeavesTabToTheShell(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = AppSettings()
        settings.completesOnTab = false
        settings.completesWhileTyping = false
        settings.assistant = .off
        let harness = try await Self.harness(shell, home: home, services: ShellServices(settings: settings))
        defer { harness.close() }
        harness.type("cd pe")
        try await harness.wait { harness.pane.shell.line == "cd pe" }
        harness.press(.tab)
        try await harness.wait { harness.pane.session.text.contains("cd pears/") }
        #expect(!harness.pane.shell.menu.isOpen)
    }

    @Test(arguments: Shell.installed)
    func commandsAreRecordedWithTheirResult(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        harness.type("echo 'grün und Ã'; false")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.takesLines }
        let record = try #require(harness.pane.shell.last?.record)
        #expect(record.command == "echo 'grün und Ã'; false")
        #expect(record.exitCode == 1)
        #expect(record.directory?.hasSuffix("/fruit") == true)
        try await harness.wait { harness.pane.shell.lastOutput == "grün und Ã" }
    }

    /// The bell must not reach a program, end a search in the history or run what is on the line.
    @Test(arguments: Shell.installed)
    func theBellStaysOutOfProgramsAndSearches(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        harness.type("cat -v")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.running != nil }
        harness.type("hello")
        try await Task.sleep(for: .milliseconds(200))
        harness.press(.return)
        harness.press(.endOfInput)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.takesLines }
        try await harness.wait { harness.pane.shell.lastOutput?.contains("hello") == true }
        #expect(harness.pane.shell.lastOutput?.contains("^[") == false)

        harness.press("r", keyCode: 15, .control)
        harness.type("cat")
        try await Task.sleep(for: .milliseconds(300))
        #expect(!harness.pane.shell.menu.isOpen)
        harness.press(.return)
        if shell == .fish { harness.press(.return) }
        try await harness.wait { harness.pane.shell.running?.command == "cat -v" }
        harness.press(.endOfInput)
        try await harness.wait { harness.pane.shell.running == nil }
    }

    /// A command of vi can have two keys, and the bell between them would end it.
    @Test(arguments: Shell.installed)
    func theKeysOfViWork(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        harness.type(shell == .fish ? "fish_vi_key_bindings" : "set -o vi")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.takesLines }
        harness.type("cd ap")
        try await harness.wait { labels(harness) == ["apples"] }
        harness.press(.tab)
        try await harness.wait { harness.pane.shell.line == "cd apples/" }
        harness.press(.escape)
        try await Task.sleep(for: .milliseconds(600))
        harness.type("0")
        harness.type("d")
        try await Task.sleep(for: .milliseconds(200))
        harness.type("w")
        harness.type("iecho ")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last?.record.command.hasPrefix("echo ") == true }
        #expect(harness.pane.shell.last?.record.command == "echo apples/")
    }

    /// An empty line, a comment and Control-C each lead to a new prompt.
    @Test(arguments: Shell.installed)
    func theMenuComesBackAfterALineWithoutACommand(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        for step in 0 ..< 3 {
            switch step {
            case 0: harness.press(.return)
            case 1:
                harness.type("echo unfinished")
                harness.press("c", keyCode: 8, .control)
            default:
                harness.type("# a note")
                harness.press(.return)
            }
            try await Task.sleep(for: .milliseconds(400))
            harness.type("cd ")
            try await harness.wait { labels(harness) == ["apples", "pears"] }
            harness.press(.escape)
            harness.press("u", keyCode: 32, .control)
            try await harness.wait { harness.pane.shell.line == "" }
        }
    }

    /// While a command runs, and while a slow prompt appears.
    @Test(arguments: Shell.installed)
    func theMenuOpensForWhatWasTypedAhead(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        let slowPrompt = switch shell {
        case .fish: "function fish_prompt; sleep 0.5; echo -n 'slow > '; end"
        case .bash: "PS1='$(sleep 0.5)slow $ '"
        }
        for (command, pause) in [("sleep 1", 300), (slowPrompt, 200), ("true", 0), ("true", 100), ("true", 300)] {
            harness.type(command)
            harness.press(.return)
            try await Task.sleep(for: .milliseconds(pause))
            harness.type("cd ")
            try await harness.wait { labels(harness) == ["apples", "pears"] }
            #expect(!harness.pane.session.text.contains("24;16"), "after \(command) and \(pause) ms")
            harness.press(.escape)
            harness.press("u", keyCode: 32, .control)
            try await harness.wait { harness.pane.shell.line == "" }
        }
    }

    /// The key can come while the shell tells the app about the line.
    @Test(arguments: Shell.installed)
    func controlCEndsTheLineAtAnyMoment(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        harness.type("cd ")
        try await harness.wait { labels(harness) == ["apples", "pears"] }
        harness.press("c", keyCode: 8, .control)
        try await harness.wait { harness.pane.shell.line == "" && labels(harness).isEmpty }

        for delay in stride(from: 0, through: 120, by: 10) {
            harness.type("cd ")
            try await Task.sleep(for: .milliseconds(delay))
            harness.press("c", keyCode: 8, .control)
            try await Task.sleep(for: .milliseconds(300))
            // A Mac with much to do can need longer.
            try await harness.wait { harness.pane.shell.line == "" && labels(harness).isEmpty }
            harness.type("cd ")
            try await harness.wait { labels(harness) == ["apples", "pears"] }
            harness.press(.escape)
            harness.press("u", keyCode: 32, .control)
            try await harness.wait { harness.pane.shell.line == "" }
        }
    }

    @Test(arguments: Shell.installed)
    func aTabStartsWithACommandLikeATypedOne(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let script = home.appending(path: "It's a \"test\".command")
        try Data("#!/bin/sh\necho started with $#\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let harness = try await Self.harness(shell, home: home, start: .run(path: script.path))
        defer { harness.close() }
        let pane = try #require(harness.store.active.focusedPane)
        try await harness.wait { pane.shell.last != nil }
        #expect(pane.shell.last?.record.command.hasSuffix("test\".command'") == true)
        try await harness.wait { pane.session.text.contains("started with 0") }
    }

    @Test(arguments: Shell.installed)
    func theOutputComesBackAfterARestart(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let services = ShellServices()
        let harness = try await Self.harness(shell, home: home, services: services)
        harness.type("echo from before")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.isAtPrompt }
        try await harness.wait { harness.pane.session.text.contains("\nfrom before") }
        SavedOutput(in: harness.folder).save(try #require(harness.pane.savableOutput), for: harness.pane.id)
        harness.quit()

        let again = try await Self.harness(shell, home: home, restarting: harness.folder, services: services)
        defer { again.close() }
        try await again.wait { again.pane.session.text.contains("Restored from") && again.pane.shell.isAtPrompt }
        try await again.resizeAndRunACommand()
        #expect(again.pane.session.text.contains("from before") && again.pane.session.text.contains("Restored from"))
        // The shell deletes the file right after it showed it.
        let file = SavedOutput(in: harness.folder).file(for: again.pane.id)
        try await again.wait { !FileManager.default.fileExists(atPath: file.path) }
    }

    @Test(arguments: Shell.installed)
    func aQuestionBecomesACommandThatDoesNotRun(shell: Shell) async throws {
        let agents = try FakeAgents(["claude": """
        case "$(cat)" in *"Shell: \(shell.rawValue)"*"say that it's done"*) echo "echo 'it is done'"; echo Says so. ;; esac
        """])
        defer { agents.remove() }
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let services = agents.services()
        let harness = try await Self.harness(shell, home: home, services: services)
        defer { harness.close() }
        // The shell has reported the PATH of the user, with the real agents in it.
        services.shellStarted(path: agents.path, history: "")

        harness.type("say that it's done")
        harness.pane.shell.startQuestion()
        try await harness.wait { harness.pane.shell.line == "# say that it's done" }
        #expect(harness.pane.shell.question.state == .offered("Claude"))
        harness.press(.tab)
        try await harness.wait { harness.pane.shell.question.state == .answered("Says so.") }
        #expect(harness.pane.shell.line == "echo 'it is done'")
        #expect(harness.pane.shell.isAtPrompt)
        harness.press(.return)
        try await harness.wait { harness.pane.shell.lastOutput == "it is done" && harness.pane.shell.takesLines }

        harness.pane.shell.edit(.run("echo 'run by the app'"))
        try await harness.wait { harness.pane.shell.last?.record.command == "echo 'run by the app'" }
        #expect(harness.pane.shell.last?.record.exitCode == 0)
    }

    @Test(arguments: Shell.installed)
    func anAgentSeesWhatAFailedCommandPrinted(shell: Shell) async throws {
        let agents = try FakeAgents(["claude": """
        case "$(cat)" in *"output:"*"the disk is full"*"Question:"*) echo "echo fixed"; echo Repairs it. ;; esac
        """])
        defer { agents.remove() }
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let services = agents.services()
        let harness = try await Self.harness(shell, home: home, services: services)
        defer { harness.close() }
        services.shellStarted(path: agents.path, history: "")

        harness.type("echo the disk is 'full'; false")
        harness.press(.return)
        // Fish reports its prompt before it draws it.
        try await harness.wait { harness.pane.shell.canFix && harness.pane.shell.lastOutput == "the disk is full" }
        harness.pane.shell.fixLast()
        try await harness.wait { harness.pane.shell.question.state == .answered("Repairs it.") }
        #expect(harness.pane.shell.line == "echo fixed")
    }

    @Test(arguments: Shell.installed)
    func theMenuStaysClosedInTheMiddleOfAWord(shell: Shell) async throws {
        let home = try Self.makeHome(for: shell)
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(shell, home: home)
        defer { harness.close() }
        harness.type("echo x")
        harness.press(.left)
        harness.type("apples")
        try await harness.wait { harness.pane.shell.line == "echo applesx" }
        try await Task.sleep(for: .milliseconds(500))
        #expect(labels(harness).isEmpty)
    }
}

struct UserShellTests {
    private func command(login: String, chosen: String?) throws -> String? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "zsh"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let integration = try AgentIntegration(
            folder: folder, bashScript: URL(filePath: "/a/skein.bash"), fishScript: URL(filePath: "/it's/skein.fish"),
            loginShell: login
        ) { _, _ in }
        let settings = AppSettings()
        settings.shell = chosen
        integration.apply(settings)
        return integration.command
    }

    @Test func theChosenShellStartsInsteadOfTheLoginShell() throws {
        #expect(try command(login: "/bin/zsh", chosen: nil) == nil)
        #expect(try command(login: "/bin/zsh", chosen: "/bin/zsh") == nil)
        #expect(try command(login: "/bin/zsh", chosen: "/bin/bash") == "/usr/bin/env '/bin/bash' --init-file '/a/skein.bash'")
        #expect(try command(login: "/bin/bash", chosen: "/bin/zsh") == "/usr/bin/env '/bin/zsh' --login")
        #expect(try command(login: "/bin/zsh", chosen: "/gone/fish") == nil)
        #expect(try command(login: "/usr/bin/fish", chosen: nil)
            == #"/usr/bin/env '/usr/bin/fish' --login --init-command 'source '\''/it\'\''s/skein.fish'\'''"#)
    }

    @Test func theShellsOfThisMacAreFound() {
        let shells = UserShell.installed()
        #expect(shells.contains("/bin/zsh") && shells.contains("/bin/bash"))
        #expect(UserShell.installed(in: ["/nowhere"]).isEmpty)
    }
}

struct ShellDoorTests {
    @Test func theHistoryOfFishIsRead() {
        let text = """
        - cmd: ls -la
          when: 1766660000
        - cmd: printf 'a\\\\nb'\\necho Ã
          when: 1766660001
          paths:
            - a
        """
        let records = ShellHistoryFile.parseFish(Data(text.utf8))
        #expect(records.map(\.command) == ["ls -la", "printf 'a\\nb'\necho Ã"])
        #expect(records.map(\.date.timeIntervalSince1970) == [1_766_660_000, 1_766_660_001])
    }

    @Test func aChangeIsTheAnswerToTheNextLine() {
        var sent: [String] = []
        let door = ShellDoor { sent.append($0) }
        door.lineStarted(in: .fish)
        door.edit(.replace(line: 4, from: 1, to: 2, text: "a\0b ü"))
        #expect(sent == [ShellDoor.bell])
        let line = ShellLine(id: 4, text: "abc", cursor: 3)
        #expect(door.takeEdits(for: line) == "replace\u{0}4\u{0}1\u{0}2\u{0}ab ü\u{0}")
        #expect(door.takeEdits(for: line).isEmpty)
        door.lineStarted(in: .zsh)
        door.edit(.run("ls"))
        #expect(sent.last == ShellEdit.run("ls").keys)
        #expect(!door.isOpen)
    }

    /// Return is pressed before the first prompt, and more is typed until the shell says that it runs the command.
    @Test func whatIsTypedWhileACommandStartsIsForTheNextLine() async throws {
        var sent: [String] = []
        let door = ShellDoor { sent.append($0) }
        door.pressed(.leaves)
        door.lineStarted(in: .bash)
        door.pressed(.changes)
        door.commandStarted()
        try await Task.sleep(for: .milliseconds(100))
        #expect(sent.isEmpty, "the command would get the key")
        door.lineStarted(in: .bash)
        for _ in 0 ..< 500 where sent.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(sent == [ShellDoor.bell])

        door.pressed(.changes)
        door.pressed(.leaves)
        door.commandStarted()
        door.lineStarted(in: .bash)
        try await Task.sleep(for: .milliseconds(100))
        #expect(sent.count == 1, "nothing was typed after Return")
    }

    @Test func aLostControlCEmptiesTheLine() {
        let door = ShellDoor { _ in }
        let line = ShellLine(id: 7, text: "make", cursor: 4)
        door.lineStarted(in: .fish)
        door.pressed(.cancels)
        for _ in 0 ..< 2 {
            #expect(door.takeEdits(for: line) == ShellEdit.set("", line: 7).answer, "until the line is empty")
        }
        #expect(door.takeEdits(for: ShellLine(id: 8, text: "", cursor: 0)).isEmpty)
        #expect(door.takeEdits(for: line).isEmpty, "typed after the line was empty")

        door.pressed(.cancels)
        door.pressed(.changes)
        #expect(door.takeEdits(for: line).isEmpty, "the user goes on typing")
        door.pressed(.cancels)
        door.edit(.set("ls"))
        #expect(door.takeEdits(for: line) == ShellEdit.set("ls").answer, "the app has a new line for it")
    }
}
