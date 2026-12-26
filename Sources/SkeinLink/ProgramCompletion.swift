import Foundation

/// Asks a program for its own completions where the shell has none. Many programs can answer that: they bring a query
/// for the completion scripts, and only the script is missing. The shell passes its matches through here, in its folder
/// and with its environment.
public enum ProgramCompletion {
    /// How a program wants to be asked.
    enum Query: Equatable {
        /// Programs made with Cobra: a hidden command, with explanations.
        case cobra
        /// The line in a variable, answered by the program itself or by one that comes with it.
        case line(by: String?)
        case npm
    }

    /// Only programs that are known to have a query. Another one would do whatever it does with these arguments.
    static let queries: [String: Query] = {
        let cobra = [
            "argocd", "cilium", "cosign", "crane", "docker", "doctl", "eksctl", "flux", "gh", "glab", "golangci-lint",
            "goreleaser", "hcloud", "helm", "hugo", "istioctl", "k3d", "kind", "kubectl", "minikube", "nerdctl", "oc",
            "podman", "pulumi", "skaffold", "stern", "supabase", "velero",
        ]
        let hashicorp = ["boundary", "consul", "nomad", "packer", "terraform", "tofu", "vault"]
        var queries: [String: Query] = ["npm": .npm, "aws": .line(by: "aws_completer")]
        for name in cobra { queries[name] = .cobra }
        for name in hashicorp { queries[name] = .line(by: nil) }
        return queries
    }()

    /// The scripts for Docker know its own commands, but not those of its plugins, such as "docker compose".
    private static let incomplete: Set = ["docker"]
    private static let patience = Duration.seconds(5)
    private static let limit = 2000

    /// The message of the shell, with the matches of the program if it has better ones. The alias is what the first
    /// word of the command stands for, if the shell knows one. The shell can also know from a script that the program is
    /// made with Cobra.
    public static func extend(
        _ message: Data, alias: String = "", isCobra: Bool = false,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        folder: URL = URL(filePath: FileManager.default.currentDirectoryPath)
    ) async -> Data {
        guard var matches = ShellMatches(message),
              let line = CommandWords(matches.textBeforeCursor, alias: alias)
        else { return message }
        if let query = queries[line.program] ?? (isCobra ? .cobra : nil),
           !matches.hasWords || incomplete.contains(line.program),
           let found = await ask(line, query, environment: environment, folder: folder),
           !(matches.hasWords && found.words.isEmpty) {
            matches.take(found.words, before: line.typedCount, keepsFiles: found.allowsFiles)
        }
        if line.program == "make", !matches.hasWords, !line.typed.hasPrefix("-") {
            let targets = MakeTargets(in: folder).words
            if !targets.isEmpty { matches.take(targets, before: line.typedCount, keepsFiles: true) }
        }
        if PackageScripts.fits(line) {
            let scripts = PackageScripts(in: folder)
            if line.program == "yarn", !matches.hasWords, !line.typed.hasPrefix("-") {
                let commands = line.arguments.isEmpty ? PackageScripts.yarnCommands : []
                let own = scripts.words.filter { script in !commands.contains { $0.text == script.text } }
                matches.take(own + commands, before: line.typedCount, keepsFiles: false)
            }
            matches.explain(scripts.commands)
        }
        return matches.message
    }

    struct Word: Equatable {
        let text: String
        var note = ""
        var end = " "

        /// As it has to stand in the line.
        var escaped: String {
            text.replacing(/[^\p{L}\p{N}_@%+=:,.\/~^-]/) { "\\" + $0.output }
        }
    }

    private static func ask(
        _ line: CommandWords, _ query: Query, environment: [String: String], folder: URL
    ) async -> (words: [Word], allowsFiles: Bool)? {
        guard let answer = await answer(to: line, query, environment: environment, folder: folder) else { return nil }
        if !answer.words.isEmpty || line.typed.isEmpty || line.typed.hasPrefix("-") { return answer }
        // Nothing starts like the word, so the app gets everything in this place and looks for a similar one.
        var open = line
        open.typed = ""
        return await self.answer(to: open, query, environment: environment, folder: folder)
    }

    private static func answer(
        to line: CommandWords, _ query: Query, environment: [String: String], folder: URL
    ) async -> (words: [Word], allowsFiles: Bool)? {
        let words = [line.program] + line.arguments + [line.typed]
        var environment = environment
        var program = line.program
        var arguments: [String] = []
        switch query {
        case .cobra: arguments = ["__complete"] + words.dropFirst()
        case let .line(helper):
            program = helper ?? program
            environment["COMP_LINE"] = words.joined(separator: " ")
            environment["COMP_POINT"] = String(words.joined(separator: " ").utf8.count)
        case .npm:
            arguments = ["completion", "--"] + words
            environment["COMP_CWORD"] = String(words.count - 1)
            environment["COMP_LINE"] = words.joined(separator: " ")
            environment["COMP_POINT"] = String(words.joined(separator: " ").utf8.count)
            environment["NPM_CONFIG_UPDATE_NOTIFIER"] = "false"
        }
        guard let file = LocalCommand.find(program, in: environment["PATH"] ?? ""),
              let result = try? await LocalCommand.run(
                  file, arguments, environment: environment, folder: folder, timeout: patience
              )
        else { return nil }
        if query == .cobra { return cobraWords(in: result.output) }
        guard result.status == 0 else { return nil }
        let found = result.output.split(whereSeparator: \.isWhitespace).prefix(limit).map { word(String($0)) }
        return (found, found.isEmpty)
    }

    /// One word in each line, with its explanation behind a tab, and at the end what the shell should do with them.
    static func cobraWords(in output: String) -> (words: [Word], allowsFiles: Bool)? {
        var lines = output.split(whereSeparator: \.isNewline).map(String.init)
        guard let last = lines.popLast(), last.hasPrefix(":"), let directive = Int(last.dropFirst()) else { return nil }
        let (hasFailed, takesNoSpace, takesNoFiles, wantsSomeFiles) =
            (directive & 1 != 0, directive & 2 != 0, directive & 4 != 0, directive & 24 != 0)
        guard !hasFailed else { return nil }
        // Then the lines are endings of files or a folder to look in.
        if wantsSomeFiles { return ([], true) }
        let words = lines.filter { !$0.hasPrefix("_activeHelp_") }.prefix(limit).map { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            var word = word(parts[0], note: parts.count > 1 ? parts[1] : "")
            if takesNoSpace { word.end = "" }
            return word
        }
        return (words.filter { !$0.text.isEmpty }, !takesNoFiles)
    }

    private static func word(_ text: String, note: String = "") -> Word {
        Word(text: text, note: note, end: text.hasSuffix("=") ? "" : " ")
    }
}

/// The words of the command at the cursor, as far as they are plain. The last one is still being typed.
struct CommandWords: Equatable {
    private(set) var program: String
    private(set) var arguments: [String]
    var typed: String
    /// How many characters of the line the typed word has.
    let typedCount: Int

    private static let prefixes: Set = ["sudo", "command", "builtin", "exec", "nohup", "time", "env", "noglob"]

    /// Nil where the shell would change the words, and at the name of the program itself.
    init?(_ text: String, alias: String = "") {
        guard let command = text.split(omittingEmptySubsequences: false, whereSeparator: { "|;&(\n".contains($0) }).last,
              !(command + alias).contains(where: { "\"'`$\\<>{}*?".contains($0) })
        else { return nil }
        var words = command.split(whereSeparator: \.isWhitespace).map(String.init)
        typed = command.last?.isWhitespace == false ? words.popLast() ?? "" : ""
        typedCount = typed.unicodeScalars.count
        while let first = words.first, Self.prefixes.contains(first) || first.contains("=") { words.removeFirst() }
        if !alias.isEmpty, !words.isEmpty {
            words.replaceSubrange(0 ... 0, with: alias.split(whereSeparator: \.isWhitespace).map(String.init))
        }
        guard let first = words.first else { return nil }
        program = URL(filePath: first).lastPathComponent
        arguments = Array(words.dropFirst())
    }
}

/// The message with which a shell tells the app its matches: a head of fields, then groups of five fields for a match.
struct ShellMatches {
    private struct Group {
        let head: [String]
        var entries: [[String]]

        var isFiles: Bool { entries.allSatisfy { ["file", "folder"].contains($0[3]) } }
    }

    private var head: [String]
    private var groups: [Group] = []

    init?(_ message: Data) {
        guard message.starts(with: Data("matches\0".utf8)) else { return nil }
        var fields = message.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if message.last == 0 { fields.removeLast() }
        guard fields.count >= 6 else { return nil }
        head = Array(fields[..<6])
        var rest = fields[6...]
        while !rest.isEmpty {
            guard rest.first == "\u{1}", rest.count >= 5, let count = Int(rest[rest.startIndex + 4]), count >= 0,
                  rest.count >= 5 + 5 * count
            else { return nil }
            let head = Array(rest.prefix(5))
            rest = rest.dropFirst(5)
            groups.append(Group(head: head, entries: (0 ..< count).map { index in
                Array(rest.dropFirst(5 * index).prefix(5))
            }))
            rest = rest.dropFirst(5 * count)
        }
    }

    /// Whether the shell found more than files.
    var hasWords: Bool { !groups.allSatisfy(\.isFiles) }

    var textBeforeCursor: String {
        String(String.UnicodeScalarView(head[4].unicodeScalars.prefix(Int(head[3]) ?? 0)))
    }

    mutating func take(_ words: [ProgramCompletion.Word], before: Int, keepsFiles: Bool) {
        // Without words of its own, a program that takes no files says that nothing fits here.
        groups = keepsFiles ? groups.filter(\.isFiles) : []
        guard !words.isEmpty else { return }
        groups.insert(Group(
            head: ["\u{1}", "", String(before), "0", String(words.count)],
            entries: words.map { [$0.escaped, $0.text, $0.note, "", $0.end] }
        ), at: 0)
        // The app needs no help from anywhere else.
        head[5] = ""
    }

    mutating func explain(_ notes: [String: String]) {
        for group in groups.indices {
            for entry in groups[group].entries.indices where groups[group].entries[entry][3].isEmpty {
                if let note = notes[groups[group].entries[entry][1]] { groups[group].entries[entry][2] = note }
            }
        }
    }

    var message: Data {
        let fields = head + groups.flatMap { $0.head + $0.entries.flatMap(\.self) }
        return Data(fields.flatMap { Array($0.utf8) + [0] })
    }
}
