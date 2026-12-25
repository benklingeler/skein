import Foundation

/// Adds the sk command, the skill and the hooks of the app to the user's programs, or takes them out again.
public struct Installer {
    private let app: URL
    private let folder: URL
    private let environment: [String: String]
    private let say: (String) -> Void

    /// The app is the one to install from, the folder the one that holds the link to it.
    public init(
        app: URL, folder: URL = Connection.folder,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        say: @escaping (String) -> Void = { _ in }
    ) {
        self.app = app
        self.folder = folder
        self.environment = environment
        self.say = say
    }

    /// Installs for the named agents, or for all that are on this Mac. What fails does not stop the rest.
    public func install(for named: [Agent]) throws(Command.Failure) {
        do {
            try AppLink.point(to: app, in: folder)
        } catch {
            throw Command.Failure(description: "the link to the app could not be made: \(error.localizedDescription)")
        }
        var failed = 0
        attempt("sk", &failed) {
            try linkCommand()
            return isOnPath(commandFile.deletingLastPathComponent())
                ? tilde(commandFile) : "\(tilde(commandFile)), but that folder is not in your PATH"
        }
        if named != [.claude] {
            attempt("Skill", &failed) {
                try linkSkill()
                return tilde(skillFile)
            }
        }
        for agent in agents(named) {
            attempt(agent.name, &failed) {
                guard program(agent.program) != nil else { throw notInstalled(agent) }
                return try install(agent)
            }
        }
        if failed > 0 { throw Command.Failure(description: "\(failed) of these could not be installed") }
    }

    /// Without names it removes everything, also the sk command and the skill.
    public func uninstall(for named: [Agent]) throws(Command.Failure) {
        var failed = 0
        for agent in agents(named) {
            attempt(agent.name, &failed) { try remove(agent) ? "removed" : "was not installed" }
        }
        if named.isEmpty {
            attempt("Skill", &failed) { try unlink(skillFile, ours: "/skills/skein") ? "removed" : "was not installed" }
            attempt("sk", &failed) {
                try unlink(commandFile, ours: "/Contents/MacOS/sk") ? "removed" : "was not installed"
            }
        }
        if failed > 0 { throw Command.Failure(description: "\(failed) of these could not be removed") }
    }

    /// Codex and Copilot have copies of the hooks. This brings those that are installed up to date with the app;
    /// the other agents read everything from the app. Links to the folder of an earlier version lead to the new one.
    public func refresh() throws {
        if isOurs(commandFile, "/Contents/MacOS/sk") { try linkCommand() }
        if isOurs(skillFile, "/skills/skein") { try linkSkill() }
        if try codexHooks().hasOurs { try installCodexHooks() }
        if FileManager.default.fileExists(atPath: copilotHooks.path) { try installCopilotHooks() }
    }

    private func agents(_ named: [Agent]) -> [Agent] {
        named.isEmpty ? Agent.allCases.filter { program($0.program) != nil } : named
    }

    private func attempt(_ name: String, _ failed: inout Int, _ step: () throws -> String) {
        let label = name.padding(toLength: 9, withPad: " ", startingAt: 0)
        do {
            say(label + (try step()))
        } catch {
            failed += 1
            say(label + "failed: " + ((error as? Command.Failure)?.description ?? error.localizedDescription))
        }
    }

    private func notInstalled(_ agent: Agent) -> Command.Failure {
        Command.Failure(description: "there is no \(agent.program) command on this Mac")
    }

    // MARK: Agents

    private func install(_ agent: Agent) throws -> String {
        let source = files(of: agent)
        switch agent {
        case .claude:
            try run("claude", "plugin", "marketplace", "add", source.withoutTrailingSlash)
            try run("claude", "plugin", "install", "skein@skein")
            return "installed for new sessions"
        case .gemini:
            guard linkedExtension != source.withoutTrailingSlash else { return "installed" }
            if linkedExtension != nil { try run("gemini", "extensions", "uninstall", "skein") }
            try run("gemini", "extensions", "link", source.withoutTrailingSlash, "--consent")
            return "installed for new sessions"
        case .codex:
            try installCodexHooks()
            return "installed, open /hooks in Codex once to allow its hooks (not tested with Codex yet)"
        case .copilot:
            try installCopilotHooks()
            return "installed for new sessions (not tested with Copilot yet)"
        }
    }

    private func files(of agent: Agent) -> URL {
        AppLink.integrations(in: folder).appending(path: agent.rawValue)
    }

    private func installCodexHooks() throws {
        let ours = try Data(contentsOf: files(of: .codex).appending(path: "hooks.json"))
        try changeCodexHooks { $0.add(try HookFile(ours, name: "hooks.json")) }
    }

    private func installCopilotHooks() throws {
        let hooks = try Data(contentsOf: files(of: .copilot).appending(path: "hooks.json"))
        guard (try? Data(contentsOf: copilotHooks)) != hooks else { return }
        try FileManager.default.createDirectory(
            at: copilotHooks.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try hooks.write(to: copilotHooks, options: .atomic)
    }

    /// False if there was nothing to remove.
    private func remove(_ agent: Agent) throws -> Bool {
        switch agent {
        case .claude:
            guard hasClaudePlugin else { return false }
            try run("claude", "plugin", "uninstall", "skein@skein")
            try run("claude", "plugin", "marketplace", "remove", "skein")
        case .gemini:
            guard linkedExtension != nil else { return false }
            try run("gemini", "extensions", "uninstall", "skein")
        case .codex:
            return try changeCodexHooks { $0.removeOurs() }
        case .copilot:
            guard FileManager.default.fileExists(atPath: copilotHooks.path) else { return false }
            try FileManager.default.removeItem(at: copilotHooks)
        }
        return true
    }

    private var home: URL {
        environment["HOME"].map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    private func settings(_ variable: String, _ standard: String) -> URL {
        environment[variable].flatMap { $0.isEmpty ? nil : URL(filePath: $0, directoryHint: .isDirectory) }
            ?? home.appending(path: standard)
    }

    private var hasClaudePlugin: Bool {
        struct Settings: Decodable { let enabledPlugins: [String: Bool]? }
        let file = settings("CLAUDE_CONFIG_DIR", ".claude").appending(path: "settings.json")
        guard let data = try? Data(contentsOf: file) else { return false }
        return (try? JSONDecoder().decode(Settings.self, from: data))?.enabledPlugins?["skein@skein"] != nil
    }

    /// Where Gemini reads its skein extension from.
    private var linkedExtension: String? {
        struct Record: Decodable { let source: String }
        let file = settings("GEMINI_CLI_HOME", "")
            .appending(path: ".gemini/extensions/skein/.gemini-extension-install.json")
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }?.source
    }

    private var copilotHooks: URL { settings("COPILOT_HOME", ".copilot").appending(path: "hooks/skein.json") }

    /// Written through a link, as some keep their settings elsewhere.
    private var codexHooksFile: URL {
        settings("CODEX_HOME", ".codex").appending(path: "hooks.json").resolvingSymlinksInPath()
    }

    /// A file that does not exist is an empty one. One that cannot be read must not be written over.
    private func codexHooks() throws -> HookFile {
        do {
            return try HookFile(Data(contentsOf: codexHooksFile), name: tilde(codexHooksFile))
        } catch CocoaError.fileReadNoSuchFile {
            return HookFile()
        }
    }

    /// Other hooks in the file stay.
    @discardableResult
    private func changeCodexHooks(_ change: (inout HookFile) throws -> Void) throws -> Bool {
        let file = codexHooksFile, old = try codexHooks()
        var new = old
        try change(&new)
        guard new != old else { return false }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try new.data().write(to: file, options: .atomic)
        return true
    }

    // MARK: Links

    private var commandFile: URL { home.appending(path: ".local/bin/sk") }
    /// Read by Gemini, Codex, Copilot, Cursor and opencode. Claude Code gets the skill with its plugin.
    private var skillFile: URL { home.appending(path: ".agents/skills/skein") }

    private func linkCommand() throws {
        try link(commandFile, to: AppLink.command(in: folder), ours: "/Contents/MacOS/sk")
    }

    private func linkSkill() throws {
        let skill = AppLink.integrations(in: folder).appending(path: "claude/plugins/skein/skills/skein")
        try link(skillFile, to: skill, ours: "/skills/skein")
    }

    private func link(_ file: URL, to target: URL, ours: String) throws {
        guard try !exists(file) || isOurs(file, ours) else {
            throw Command.Failure(description: "\(tilde(file)) exists and is something else")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AppLink.replaceLink(at: file, with: target)
    }

    private func unlink(_ file: URL, ours: String) throws -> Bool {
        guard isOurs(file, ours) else { return false }
        try FileManager.default.removeItem(at: file)
        return true
    }

    /// A link that points into the app, directly or through the link to it.
    private func isOurs(_ file: URL, _ ending: String) -> Bool {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: file.withoutTrailingSlash)
        else { return false }
        let folders = [folder, EarlierData.folder(beside: folder)]
        return target.hasSuffix(ending) && (target.contains("/Skein.app/")
            || folders.contains { target.hasPrefix(AppLink.file(in: $0).withoutTrailingSlash + "/") })
    }

    private func exists(_ file: URL) throws -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: file.withoutTrailingSlash)) != nil
    }

    private func tilde(_ file: URL) -> String {
        let path = file.path(percentEncoded: false), home = home.withoutTrailingSlash
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: Programs

    private var searchPath: [String] { (environment["PATH"] ?? "").split(separator: ":").map(String.init) }

    private func isOnPath(_ folder: URL) -> Bool { searchPath.contains(folder.withoutTrailingSlash) }

    private func program(_ name: String) -> URL? {
        searchPath.lazy.map { URL(filePath: $0).appending(path: name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }
    }

    private func run(_ name: String, _ arguments: String...) throws {
        guard let file = program(name) else { throw Command.Failure(description: "there is no \(name) command") }
        let process = Process(), output = Pipe()
        process.executableURL = file
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let reason = text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "no reason given"
            throw Command.Failure(description: "\(name) \(arguments.prefix(3).joined(separator: " ")): \(reason)")
        }
    }
}

/// A file with hooks per event, as Codex has it. What this does not know stays as it is.
struct HookFile: Equatable {
    private var content: NSDictionary = [:]

    init() {}

    init(_ data: Data, name: String) throws(Command.Failure) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              object["hooks"] == nil || object["hooks"] is [String: [[String: Any]]]
        else { throw Command.Failure(description: "\(name) cannot be read") }
        content = object
    }

    var hasOurs: Bool { hooks.values.joined().contains(where: Self.isOurs) }

    private var hooks: [String: [[String: Any]]] {
        get { content["hooks"] as? [String: [[String: Any]]] ?? [:] }
        set {
            let changed = NSMutableDictionary(dictionary: content)
            changed["hooks"] = newValue
            content = changed
        }
    }

    mutating func add(_ other: HookFile) {
        removeOurs()
        hooks.merge(other.hooks) { $0 + $1 }
    }

    mutating func removeOurs() {
        guard hasOurs else { return }
        hooks = hooks.compactMapValues { groups in
            let others = groups.filter { !Self.isOurs($0) }
            return others.isEmpty && !groups.isEmpty ? nil : others
        }
    }

    private static func isOurs(_ group: [String: Any]) -> Bool {
        (group["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.contains("$TERMINAL_SK") == true }
    }

    func data() throws -> Data {
        try JSONSerialization.data(
            withJSONObject: content, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }
}
