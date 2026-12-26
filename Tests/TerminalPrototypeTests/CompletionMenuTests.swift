import Foundation
import Testing
@testable import TerminalPrototype

struct ShellMessageTests {
    private nonisolated func message(_ fields: String...) -> ShellMessage? {
        ShellMessage(Data(fields.joined(separator: "\0").utf8))
    }

    @Test func messagesOfTheShellAreRead() throws {
        #expect(message("shell", "/bin:/usr/bin", "/Users/a/.zsh_history")
            == .shell(path: "/bin:/usr/bin", history: "/Users/a/.zsh_history"))
        #expect(message("prompt", "3", "vi", "off") == .prompt(line: 3, isVi: true, hasComments: false))
        #expect(message("prompt", "3", "emacs", "on", "fish")
            == .prompt(line: 3, isVi: false, hasComments: true, shell: .fish))
        #expect(message("line", "4", "2", "ls ö") == .line(ShellLine(id: 4, text: "ls ö", cursor: 2)))
        #expect(message("ask", "5", "question", "find large files", "HOME", "/Users/a", "EMPTY", "")
            == .ask(line: 5, question: "find large files", environment: ["HOME": "/Users/a", "EMPTY": ""]))
        #expect(message("ask", "5", "fix", "") == .ask(line: 5, question: nil, environment: [:]))
        #expect(message("accepted") == .accepted)
        #expect(message("started", "make", "~ $ ") == .started(command: "make", prompt: "~ $ "))
        guard case let .finished(record) = message("finished", "2", "1.5", "/tmp", "make") else {
            Issue.record("no finished command")
            return
        }
        #expect(record.command == "make" && record.directory == "/tmp" && record.exitCode == 2 && record.seconds == 1.5)
        #expect(message("later", "1") == nil)
        #expect(message("line", "x", "2", "ls") == nil)
        #expect(message("matches", "1", "typed", "3", "ls ", "", "\u{1}", "file", "0", "0", "2", "a") == nil)
    }

    @Test func matchesFromSeveralSourcesAreMerged() throws {
        guard case let .matches(matches) = message(
            "matches", "7", "tab", "6", "git ch", "",
            "\u{1}", "command", "2", "0", "2", "checkout ", "checkout ", "", "", "", "cherry", "cherry", "Find commits", "", " ",
            "\u{1}", "alias", "2", "0", "1", "checkout", "checkout", "Switch branches", "", " "
        ) else {
            Issue.record("no matches")
            return
        }
        #expect(matches.reason == .tab)
        #expect(matches.completions.map(\.text) == ["checkout", "cherry"])
        #expect(matches.completions.map(\.note) == ["Switch branches", "Find commits"])
        #expect(matches.completions.map(\.end) == [" ", " "])
        #expect(matches.completions.allSatisfy { $0.kind == .value && $0.before == 2 })
    }

    @Test func programsComeWithoutVariablesAndShortNamesFirst() throws {
        guard case let .matches(matches) = message(
            "matches", "1", "typed", "2", "gi", "",
            "\u{1}", "external command", "2", "0", "2", "git-lfs", "git-lfs", "", "", " ", "git", "git", "", "", " ",
            "\u{1}", "parameter", "2", "0", "1", "GID", "GID", "", "", "="
        ) else {
            Issue.record("no matches")
            return
        }
        #expect(matches.completions.map(\.text) == ["git", "git-lfs"])
        #expect(matches.completions.allSatisfy { $0.kind == .command })
    }

    @Test func editsReachTheShellWithoutCharactersThatActAsKeys() {
        #expect(ShellEdit.replace(line: 9, from: 3, to: 5, text: "a b/ü").keys
            == "\u{1B}[83;75~replace 9 a\\x20b\\x2f\\xc3\\xbc 3 5\u{1B}[201~")
        #expect(ShellEdit.run("ls\n").keys == "\u{1B}[83;75~run 0 ls\\x0a\u{1B}[201~")
    }
}

struct CompletionMenuTests {
    private final class Shell {
        var edits: [ShellEdit] = []
        var uses: [String: Int] = [:]
        lazy var menu = CompletionMenu(
            edit: { [unowned self] in edits.append($0) }, uses: { [unowned self] in $0.map { self.uses[$0] ?? 0 } }
        )

        func type(_ text: String, id: Int) {
            menu.lineChanged(to: ShellLine(id: id, text: text, cursor: text.unicodeScalars.count))
        }

        func find(_ words: [String], typed: Int, in text: String, id: Int, reason: CompletionMatches.Reason = .typed) {
            menu.found(CompletionMatches(
                line: ShellLine(id: id, text: text, cursor: text.unicodeScalars.count), reason: reason,
                completions: words.map {
                    Completion(text: $0, label: $0, note: "", kind: .value, end: " ", before: typed, after: 0)
                }
            ))
        }

        var offered: [String] { menu.completions.map(\.text) }
    }

    private let shell = Shell()

    @Test func typingNarrowsTheMenuDown() {
        shell.type("git ", id: 1)
        shell.find(["add", "checkout", "cherry-pick", "commit", "stash"], typed: 0, in: "git ", id: 1)
        #expect(shell.offered.count == 5)
        #expect(shell.menu.selected == nil)
        shell.type("git c", id: 2)
        #expect(shell.offered == ["checkout", "cherry-pick", "commit"])
        #expect(shell.menu.typedCount == 1)
        shell.type("git chp", id: 3)
        #expect(shell.offered == ["cherry-pick"], "letters in between may be missing")
        shell.type("git cherry-pick", id: 4)
        #expect(!shell.menu.isOpen, "a complete word needs no menu")
        shell.type("gi", id: 5)
        #expect(!shell.menu.isOpen)
        shell.type("git c", id: 6)
        #expect(!shell.menu.isOpen, "a new word asks again")
    }

    @Test func whatTheUserRunsMostComesFirst() {
        shell.uses = ["git commit": 9, "git checkout": 2]
        shell.type("git c", id: 1)
        shell.find(["checkout", "cherry-pick", "commit"], typed: 1, in: "git c", id: 1)
        #expect(shell.offered == ["commit", "checkout", "cherry-pick"])
    }

    @Test func returnRunsTheLineUnlessACompletionIsChosen() {
        shell.type("git c", id: 1)
        shell.find(["checkout", "commit"], typed: 1, in: "git c", id: 1)
        #expect(!shell.menu.handle(.up), "goes back in the history")
        #expect(!shell.menu.isOpen)

        shell.find(["checkout", "commit"], typed: 1, in: "git c", id: 1)
        #expect(!shell.menu.handle(.accept))
        #expect(!shell.menu.isOpen)
        shell.find(["checkout", "commit"], typed: 1, in: "git c", id: 1)
        #expect(!shell.menu.isOpen, "the line is gone")

        shell.menu.lineStarted(ShellLine(id: 2, text: "", cursor: 0))
        shell.find(["checkout", "commit"], typed: 1, in: "git c", id: 1)
        #expect(!shell.menu.isOpen, "the matches are for the line before")
        shell.type("git c", id: 3)
        shell.find(["checkout", "commit"], typed: 1, in: "git c", id: 3)
        #expect(shell.menu.handle(.down) && shell.menu.handle(.down))
        #expect(shell.menu.selected == 1)
        #expect(shell.menu.handle(.accept))
        #expect(shell.edits == [.replace(line: 3, from: 4, to: 5, text: "commit ")])
        #expect(!shell.menu.isOpen)
    }

    @Test func theArrowsStartOverAtTheEnd() {
        shell.type("x ", id: 1)
        shell.find(["a", "b", "c"], typed: 0, in: "x ", id: 1)
        #expect(shell.menu.handle(.backTab))
        #expect(shell.menu.selected == 2)
        #expect(shell.menu.handle(.down))
        #expect(shell.menu.selected == 0)
        #expect(shell.menu.handle(.up))
        #expect(shell.menu.selected == 2)
        #expect(shell.menu.handle(.escape))
        #expect(!shell.menu.isOpen)
        #expect(!shell.menu.handle(.tab), "a closed menu leaves the keys to the shell")
    }

    @Test func tabTakesTheOnlyMatch() {
        shell.type("vim REA", id: 1)
        shell.find(["README.md"], typed: 3, in: "vim REA", id: 1, reason: .tab)
        #expect(shell.edits == [.replace(line: 1, from: 4, to: 7, text: "README.md ")])
        #expect(!shell.menu.isOpen)
    }

    @Test func tabTypesWhatAllMatchesHaveInCommon() {
        shell.type("git ch", id: 1)
        shell.find(["cherry", "cherry-pick"], typed: 2, in: "git ch", id: 1, reason: .tab)
        #expect(shell.edits == [.replace(line: 1, from: 4, to: 6, text: "cherry")])
        #expect(shell.menu.selected == 0)
        shell.type("git cherry", id: 2)
        #expect(shell.offered == ["cherry", "cherry-pick"])
        #expect(shell.menu.handle(.tab))
        #expect(shell.menu.selected == 1)
        #expect(shell.menu.handle(.accept))
        #expect(shell.edits.last == .replace(line: 2, from: 4, to: 10, text: "cherry-pick "))
    }

    @Test func tabWaitsForTheCharactersTypedRightBeforeIt() {
        shell.type("git c", id: 1)
        shell.find(["checkout", "commit"], typed: 1, in: "git c", id: 1)
        shell.menu.passed()
        #expect(shell.menu.handle(.tab))
        #expect(shell.edits.isEmpty)
        shell.type("git co", id: 2)
        #expect(shell.edits == [.replace(line: 2, from: 4, to: 6, text: "commit ")])
    }

    @Test func tabDoesNotWaitForever() async throws {
        shell.type("git c", id: 1)
        shell.find(["checkout", "commit"], typed: 1, in: "git c", id: 1)
        shell.menu.passed()
        #expect(shell.menu.handle(.tab))
        #expect(shell.menu.selected == nil)
        for _ in 0 ..< 100 where shell.menu.selected == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(shell.menu.selected == 0)
    }

    @Test func theSpaceBehindTheCursorIsNotDoubled() {
        shell.menu.lineChanged(to: ShellLine(id: 1, text: "git ch main", cursor: 6))
        shell.menu.found(CompletionMatches(
            line: ShellLine(id: 1, text: "git ch main", cursor: 6), reason: .tab,
            completions: [Completion(text: "checkout", label: "checkout", note: "", kind: .value, end: " ", before: 2, after: 0)]
        ))
        #expect(shell.edits == [.replace(line: 1, from: 4, to: 6, text: "checkout")])
    }

    @Test func pathsAreMatchedByTheirLastPart() {
        shell.type("ls Sources/", id: 1)
        shell.menu.found(CompletionMatches(
            line: ShellLine(id: 1, text: "ls Sources/", cursor: 11), reason: .typed,
            completions: ["SkeinLink", "TerminalPrototype"].map {
                Completion(text: "Sources/\($0)", label: $0, note: "", kind: .folder, end: "/", before: 8, after: 0)
            }
        ))
        shell.type("ls Sources/proto", id: 2)
        #expect(shell.menu.completions.map(\.label) == ["TerminalPrototype"])
        #expect(shell.menu.typedCount == 5)
        #expect(shell.menu.handle(.tab))
        #expect(shell.edits == [.replace(line: 2, from: 3, to: 16, text: "Sources/TerminalPrototype/")])
    }
}

struct CommandHistoryTests {
    private nonisolated func record(_ command: String, _ seconds: Double = 0) -> CommandRecord {
        CommandRecord(command: command, directory: "/tmp", date: Date(timeIntervalSince1970: 1000 + seconds), exitCode: 0, seconds: 1)
    }

    @Test func itKeepsCommandsInAFileOnlyForTheUser() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "commands.jsonl")
        let history = CommandHistory(file: file, limit: 3)
        for index in 0 ..< 5 { history.add(record("echo \(index)", Double(index))) }
        history.add(record("  "))
        #expect(history.records.map(\.command) == ["echo 2", "echo 3", "echo 4"])
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        #expect(CommandHistory(file: file, limit: 3).records == history.records)

        history.remove("echo 3")
        #expect(CommandHistory(file: file).records.map(\.command) == ["echo 2", "echo 4"])
        history.isSaving = false
        history.add(record("secret"))
        #expect(CommandHistory(file: file).records.map(\.command) == ["echo 2", "echo 4"])
        history.clear()
        #expect(try Data(contentsOf: file).isEmpty)
    }

    @Test func itKnowsHowOftenACommandBeginsLikeThis() {
        let history = CommandHistory()
        for command in ["git commit -m \"a b\"", "git commit --amend", "cd x && git push", "tool run fast", "tool run"] {
            history.add(record(command))
        }
        #expect(history.uses(of: ["git commit", "git push", "ls; git  commit", "git pull"]) == [2, 1, 2, 0])
        #expect(history.words(after: "tool ") == ["run"])
        #expect(history.words(after: "git") == ["commit", "push"])
        #expect(history.words(after: "git commit -m") == [], "a quoted text is no word")
        #expect(history.hasRun("tool run fast") && !history.hasRun("tool walk"))
    }

    @Test func theHistoryFileOfZshIsRead() async throws {
        // zsh writes "ü" as C3 83 9C: the second byte is BC with a mark before it.
        var data = Data("ls\n: 1700000000:3;for i in 1; do\\\necho $i\\\ndone\n: 1700000009:0;echo ".utf8)
        data.append(contentsOf: [0xC3, 0x83, 0x9C, 0x0A])
        let records = ShellHistoryFile.parse(data)
        #expect(records.map(\.command) == ["ls", "for i in 1; do\necho $i\ndone", "echo ü"])
        #expect(records[1].date == Date(timeIntervalSince1970: 1_700_000_000) && records[1].seconds == 3)

        let file = FileManager.default.temporaryDirectory.appending(path: "zsh-history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        let history = CommandHistory()
        history.add(CommandRecord(command: "own", date: Date(timeIntervalSince1970: 1_700_000_005)))
        await history.readShellHistory(at: file.path)
        #expect(history.all.map(\.command) == ["ls", "for i in 1; do\necho $i\ndone", "own"], "later ones are its own")
        #expect(history.uses(of: ["ls"]) == [1])
    }
}

struct HelpTextTests {
    @Test func commandsAndOptionsAreFound() {
        let help = HelpText("""
        usage: tool [-h] <command> ...

        A tool that does things in the right order.

        positional arguments:
          <command>
            check     Run the checks; one line
                      with counts.
            a-command-with-a-long-name
                      Explained below.

        Arguments:
          prompt        Your prompt

        Commands:
          status, st    Show the state
          run <file>    Run a file

        optional arguments:
          -h, --help            show this help message and exit
          --output FILE, -o FILE
                                Where to write
          --no-color
        \u{1B}[1mNot indented\u{1B}[0m
        """)
        #expect(help.commands.map(\.name) == ["check", "a-command-with-a-long-name", "status", "run"])
        #expect(help.commands.map(\.note) == ["Run the checks; one line", "Explained below.", "Show the state", "Run a file"])
        #expect(help.options.map(\.name) == ["-h", "--help", "--output", "-o", "--no-color"])
        #expect(help.options[1].note == "show this help message and exit")
        #expect(help.options[3].note == "Where to write")
    }

    @Test func theOptionsOfAManualPageAreFound() {
        let page = HelpText(manual: """
        N\u{8}NA\u{8}AM\u{8}ME\u{8}E
             tool – does it

             The following options are there:

             -A      Include names that begin with a dot.  Set by -a as well and
                     -b too.
             -D format
                     When printing with
                     -l, use this format.

             -r, --recursive
                     Look into folders.

        SEE ALSO
             other(1)
        """)
        #expect(page.options.map(\.name) == ["-A", "-D", "-r", "--recursive"])
        #expect(page.options.map(\.note) == [
            "Include names that begin with a dot.  Set by -a as well and", "When printing with", "Look into folders.", "Look into folders.",
        ])
        #expect(page.commands.isEmpty)
    }

    @Test func theManualHelpsWithoutStartingTheProgram() async {
        let programs = UnknownPrograms(history: CommandHistory())
        func completions(_ line: String) async -> [Completion] {
            await programs.completions(for: CompletionMatches(
                line: ShellLine(id: 1, text: line, cursor: line.count), reason: .typed,
                unknownProgram: "/nowhere/ls", completions: []
            ), path: "/usr/bin:/bin")
        }
        let options = await completions("ls -")
        #expect(options.count > 20)
        #expect(options.first { $0.text == "-S" }?.note.contains("size") == true)
        #expect(await completions("ls ").isEmpty)
    }

    @Test func aProgramIsOnlyAskedForHelpThatTheUserHasSeen() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "help-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appending(path: "tool")
        #expect(FileManager.default.createFile(atPath: program.path, contents: Data("""
        #!/bin/sh
        echo "$*" >> '\(folder.path)/calls'
        echo '  deploy    Deploy it'
        """.utf8), attributes: [.posixPermissions: 0o755]))
        let history = CommandHistory()
        let programs = UnknownPrograms(history: history)
        func completions(_ line: String) async -> [String] {
            await programs.completions(for: CompletionMatches(
                line: ShellLine(id: 1, text: line, cursor: line.count), reason: .typed,
                unknownProgram: program.path, completions: []
            ), path: "/usr/bin:/bin").map(\.text)
        }
        history.add(CommandRecord(command: "tool status", date: .now))
        #expect(await completions("tool ") == ["status"])
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "calls").path))

        history.add(CommandRecord(command: "tool --help", date: .now))
        #expect(await completions("tool ") == ["deploy", "--help", "status"])
        #expect(await completions("tool deploy ") == [], "nobody has asked for the help of this command")
        #expect(try String(contentsOf: folder.appending(path: "calls"), encoding: .utf8) == "--help\n")
    }

    @Test func theHelpOfWellKnownProgramsIsReadAtOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "help-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let programs = UnknownPrograms(history: CommandHistory())
        func completions(_ line: String) async -> [String] {
            let program = folder.appending(path: line.prefix { $0 != " " })
            return await programs.completions(for: CompletionMatches(
                line: ShellLine(id: 1, text: line, cursor: line.count), reason: .typed,
                unknownProgram: program.path, completions: []
            ), path: "/usr/bin:/bin").map(\.text)
        }
        for (name, help) in ["uv": "  run    Run it\\n  --quiet    Say less", "node": "  inspect    Look inside\\n  --watch    Repeat it"] {
            #expect(FileManager.default.createFile(atPath: folder.appending(path: name).path, contents: Data("""
            #!/bin/sh
            echo "\(name) $*" >> '\(folder.path)/calls'
            [ "$1" = run ] && printf '  --with <package>    Add it\\n' || printf '\(help)\\n'
            """.utf8), attributes: [.posixPermissions: 0o755]))
        }
        #expect(await completions("uv ") == ["run", "--quiet"])
        #expect(await completions("uv run --") == ["--with"])
        #expect(await completions("node --") == ["--watch"])
        // The option would go to a program or a script of the user.
        #expect(await completions("uv run tests --") == [])
        #expect(await completions("node inspect ") == [])
        #expect(await completions("node server.js --") == [])
        #expect(try String(contentsOf: folder.appending(path: "calls"), encoding: .utf8)
            .split(separator: "\n") == ["uv --help", "uv run --help", "node --help"])
    }
}
