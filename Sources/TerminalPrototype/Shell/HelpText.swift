import Foundation
import SkeinLink

/// The subcommands and options that the help of a program lists.
nonisolated struct HelpText: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let name: String
        var note: String
    }

    private(set) var commands: [Entry] = []
    private(set) var options: [Entry] = []

    /// A page of the manual, which only its options are taken from. What stands further to the right explains them, even
    /// if a line there begins with an option.
    init(manual text: String) {
        let plain = Self.plain(text)
        let indents = plain.split(separator: "\n").compactMap { line -> Int? in
            let indent = line.prefix { $0 == " " }.count
            return indent > 0 && line.dropFirst(indent).hasPrefix("-") ? indent : nil
        }
        let limit = (indents.min() ?? 0) + 4
        var isOpen = false
        for line in plain.split(separator: "\n") {
            let content = line.drop { $0 == " " }
            if line.count - content.count <= limit {
                isOpen = content.hasPrefix("-") && addOptions(content) != nil
            } else if isOpen {
                if let last = options.last, last.note.isEmpty {
                    let names = options.reversed().prefix { $0.note.isEmpty }.count
                    for index in options.indices.suffix(names) { options[index].note = Self.shorten(content) }
                }
                isOpen = false
            }
        }
    }

    private static func plain(_ text: String) -> String {
        // Some programs underline and embolden their help even for a pipe.
        text.replacing(/\x{1B}\[[0-9;]*m/, with: "").replacing(/.\x{08}/, with: "")
    }

    init(_ text: String) {
        let plain = Self.plain(text)
        var openName: (isOption: Bool, index: Int, indent: Int)?
        var isAtArguments = false
        for line in plain.split(separator: "\n", omittingEmptySubsequences: false) {
            let content = line.drop { $0 == " " || $0 == "\t" }
            let indent = line.count - content.count
            guard !content.isEmpty, indent > 0 else {
                openName = nil
                // What stands there are names for values, not words to type.
                if !content.isEmpty { isAtArguments = content.lowercased() == "arguments:" }
                continue
            }
            guard !isAtArguments else { continue }
            if content.hasPrefix("-") {
                openName = addOptions(content).map { (true, $0, indent) }
            } else if indent <= 8, let index = addCommand(content) {
                openName = (false, index, indent)
            } else if let open = openName, indent > open.indent {
                // The explanation stands on the next line if the name is long.
                let note = Self.shorten(content)
                if open.isOption, options[open.index].note.isEmpty { options[open.index].note = note }
                if !open.isOption, commands[open.index].note.isEmpty { commands[open.index].note = note }
                openName = nil
            }
        }
    }

    /// "-o, --output <file>   Where to write", also with "=file" and without an explanation.
    private mutating func addOptions(_ line: Substring) -> Int? {
        let (names, note) = Self.split(line)
        var last: Int?
        for name in names.matches(of: /(?:^|[\s,|\/\[])(--?[A-Za-z0-9][A-Za-z0-9_-]*)/).map({ String($0.1) })
            where !options.contains(where: { $0.name == name }) {
            options.append(Entry(name: name, note: note))
            last = options.count - 1
        }
        return last
    }

    /// "status, st    Show the state". Prose has no gap after its first word.
    private mutating func addCommand(_ line: Substring) -> Int? {
        let (names, note) = Self.split(line)
        guard let match = names.wholeMatch(of: /([a-z][A-Za-z0-9_:.-]*)\*?:?(?:, ?[a-z][\w-]*)*(?: +[<\[][^ ].*)?/) else {
            return nil
        }
        let name = String(match.1)
        guard !note.isEmpty || names.count > 12, !commands.contains(where: { $0.name == name }) else { return nil }
        commands.append(Entry(name: name, note: note))
        return commands.count - 1
    }

    private static func split(_ line: Substring) -> (names: Substring, note: String) {
        guard let gap = line.firstRange(of: /\s{2,}|\t/) else { return (line, "") }
        return (line[..<gap.lowerBound], shorten(line[gap.upperBound...]))
    }

    private static func shorten(_ note: Substring) -> String {
        let note = note.trimmingCharacters(in: .whitespaces)
        return note.count > 120 ? note.prefix(119) + "…" : note
    }
}

/// Completions for programs that the shell has none for: words from earlier commands, and what the help lists.
final class UnknownPrograms {
    private let history: CommandHistory
    private var known: [String: HelpText] = [:]

    init(history: CommandHistory) {
        self.history = history
    }

    /// Programs that are known to do nothing but print their help. Those with subcommands have one for each.
    private static let withSubcommands: Set = ["cargo", "claude", "codex", "copilot", "gemini", "swift", "terraform", "uv"]
    private static let withHelp = withSubcommands.union(["curl", "jq", "node", "tree"])
    /// The help of the compiler leaves these out.
    private static let unlisted: [String: [HelpText.Entry]] = ["swift": [
        .init(name: "build", note: "Build the package"),
        .init(name: "package", note: "Work with the package and what it depends on"),
        .init(name: "run", note: "Build and run a program of the package"),
        .init(name: "test", note: "Build and run the tests of the package"),
        .init(name: "sdk", note: "Manage Swift SDKs"),
        .init(name: "repl", note: "Start the interactive Swift"),
    ]]

    /// The help of any other program is read only if the user has asked for exactly this help before. Nobody can know
    /// what such a program does when it is started with "--help".
    func completions(for matches: CompletionMatches, path: String) async -> [Completion] {
        let before = matches.line.text(from: 0, to: matches.line.cursor)
        guard let line = before.split(omittingEmptySubsequences: false, whereSeparator: { "|;&(".contains($0) }).last,
              !line.contains(where: { "\"'`$\\".contains($0) })
        else { return [] }
        var words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let typed = line.last == " " ? "" : words.popLast() ?? ""
        guard !words.isEmpty else { return [] }

        let count = typed.unicodeScalars.count
        func completion(_ text: String, _ note: String) -> Completion {
            Completion(
                text: text, label: text, note: note, kind: text.hasPrefix("-") ? .option : .value, end: " ",
                before: count, after: 0
            )
        }
        var found: [Completion] = []
        let program = URL(filePath: matches.unknownProgram)
        if let help = await help(of: words, program: program, path: path) {
            let commands = help.commands + (words.count == 1 ? Self.unlisted[words[0]] ?? [] : [])
            found = (typed.hasPrefix("-") ? help.options : commands + help.options)
                .map { completion($0.name, $0.note) }
        } else if typed.hasPrefix("-") {
            found = await manual(of: program, path: path).options.map { completion($0.name, $0.note) }
        }
        let known = Set(found.map(\.text))
        return found + history.words(after: words.joined(separator: " "))
            .filter { !known.contains($0) && $0 != typed }
            .prefix(50).map { completion($0, "used before") }
    }

    private func help(of words: [String], program: URL, path: String) async -> HelpText? {
        let commands = Array(words.prefix { !$0.hasPrefix("-") })
        let line = commands.joined(separator: " ")
        var flag = ["--help", "-h", "help"].first { history.hasRun("\(line) \($0)") }
        if flag == nil, await hasHarmlessHelp(commands, program: program, path: path) { flag = "--help" }
        guard let flag else { return nil }
        let date = (try? FileManager.default.attributesOfItem(atPath: program.path)[.modificationDate]) as? Date
        let key = "\(program.path) \(line) \(date?.timeIntervalSince1970 ?? 0)"
        if let text = known[key] { return text }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        environment["NO_COLOR"] = "1"
        environment["PAGER"] = "cat"
        guard let result = try? await LocalCommand.run(
            program, Array(commands.dropFirst()) + [flag], environment: environment, timeout: .seconds(3)
        ) else { return nil }
        let text = HelpText(result.output.isEmpty ? result.errors : result.output)
        known[key] = text
        return text
    }

    /// A word behind the program has to be one of its commands. In "uv run tests" the last one is a program too, and
    /// the option would go there.
    private func hasHarmlessHelp(_ commands: [String], program: URL, path: String) async -> Bool {
        guard let name = commands.first, name == program.lastPathComponent else { return false }
        if commands.count == 1 { return Self.withHelp.contains(name) }
        guard Self.withSubcommands.contains(name), let last = commands.last else { return false }
        if commands.count == 2, Self.unlisted[name]?.contains(where: { $0.name == last }) == true { return true }
        let parent = await help(of: commands.dropLast(), program: program, path: path)
        return parent?.commands.contains { $0.name == last } == true
    }

    /// The page of the manual about a program. The program itself does not run for it.
    private func manual(of program: URL, path: String) async -> HelpText {
        let name = program.lastPathComponent
        let key = "man \(name) \(path)"
        if let text = known[key] { return text }
        guard name.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_.+-]*/) != nil else { return HelpText("") }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        environment["MANPAGER"] = "cat"
        environment["MANWIDTH"] = "200"
        guard let result = try? await LocalCommand.run(
            URL(filePath: "/usr/bin/man"), [name], environment: environment, timeout: .seconds(3)
        ) else { return HelpText("") }
        let text = HelpText(manual: result.status == 0 ? result.output : "")
        known[key] = text
        return text
    }
}
