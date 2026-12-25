import Foundation

/// The sk command.
public enum Command: Equatable, Sendable {
    case help
    case open(OpenRequest)
    case tell(PaneMessage)
    /// Passes on the event of an agent's hook from standard input. Only the hooks of the app call it.
    case hook(Agent)
    /// Passes on a message of the shell from standard input and prints the answer. Only the shells that cannot connect
    /// to the app themselves call it.
    case shell
    /// Without names, for all agents that are on this Mac.
    case install([Agent])
    case uninstall([Agent])

    public static let usage = """
    Opens a tab or a workspace in Skein.

      sk                    new tab in this folder
      sk <folder>           new tab in that folder
      sk <file>[:line]      open the file in a new tab
      sk -w [folder]        new workspace for this or that folder
      sk -w -n <name>       new workspace with a name of its own

    Starts Skein if it is not running.

    Inside a Skein terminal, for scripts and for agents:

      sk status <text>      show what runs here in the sidebar, until it ends
      sk status --clear     remove that text
      sk notify <text>      send a notification that leads to this terminal

    Setup:

      sk install [agent]    add this command, the skill and the hooks for Claude,
                            Gemini, Codex and Copilot, or only for the named ones
      sk uninstall [agent]  take them out again

    A folder or file with such a name opens as ./status.
    """

    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String

        public init(description: String) {
            self.description = description
        }
    }

    public init(_ arguments: [String], in directory: String) throws(Failure) {
        if arguments == ["shell"] {
            self = .shell
            return
        }
        if let command = try Self.message(arguments) {
            self = command
            return
        }
        if let command = try Self.setup(arguments) {
            self = command
            return
        }
        var path: String?
        var name: String?
        var inNewWorkspace = false
        var onlyPaths = false
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "-h" where !onlyPaths, "--help" where !onlyPaths:
                self = .help
                return
            case "--" where !onlyPaths:
                onlyPaths = true
            case "-w" where !onlyPaths, "--workspace" where !onlyPaths:
                inNewWorkspace = true
            case "-n" where !onlyPaths, "--name" where !onlyPaths:
                guard let value = rest.popFirst(), !value.isEmpty else {
                    throw Failure(description: "\(argument) needs a name")
                }
                name = value
            case _ where argument.hasPrefix("-") && !onlyPaths:
                throw Failure(description: "unknown option \(argument), see sk --help")
            default:
                guard path == nil else { throw Failure(description: "only one folder or file at a time") }
                path = argument
            }
        }
        if name != nil, !inNewWorkspace { throw Failure(description: "-n names a new workspace and needs -w") }

        var request = try Self.request(for: path ?? ".", in: directory)
        if inNewWorkspace, !request.isFolder { throw Failure(description: "-w needs a folder, not a file") }
        request.inNewWorkspace = inNewWorkspace
        request.workspaceName = name
        self = .open(request)
    }

    private static func message(_ arguments: [String]) throws(Failure) -> Command? {
        guard let name = arguments.first, ["status", "notify"].contains(name) else { return nil }
        let rest = arguments.dropFirst()
        if ["-h", "--help"].contains(rest.first) { return .help }
        if name == "status", Array(rest) == ["--clear"] { return .tell(.status("")) }
        let text = rest.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { throw Failure(description: "\(name) needs a text, see sk --help") }
        return .tell(name == "status" ? .status(text) : .notify(text))
    }

    private static func setup(_ arguments: [String]) throws(Failure) -> Command? {
        guard let name = arguments.first, ["hook", "install", "uninstall"].contains(name) else { return nil }
        let rest = arguments.dropFirst()
        if ["-h", "--help"].contains(rest.first) { return .help }
        var agents: [Agent] = []
        for text in rest {
            guard let agent = Agent(rawValue: text.lowercased()) else {
                let known = Agent.allCases.map(\.rawValue).joined(separator: ", ")
                throw Failure(description: "\(name) does not know \(text), only \(known)")
            }
            if !agents.contains(agent) { agents.append(agent) }
        }
        return switch name {
        case "hook": .hook(agents.first ?? .claude)
        case "install": .install(agents)
        default: .uninstall(agents)
        }
    }

    private static func request(for path: String, in directory: String) throws(Failure) -> OpenRequest {
        let absolute = absolute(path, in: directory)
        if OpenRequest.isFolder(absolute) != nil { return OpenRequest(path: absolute) }
        if let match = path.firstMatch(of: /^(.+?):(\d+)(?::\d+)?$/) {
            let file = Self.absolute(String(match.1), in: directory)
            if OpenRequest.isFolder(file) == false { return OpenRequest(path: file, line: Int(match.2)) }
        }
        throw Failure(description: "\(path) does not exist")
    }

    private static func absolute(_ path: String, in directory: String) -> String {
        let url = URL(filePath: path, relativeTo: URL(filePath: directory, directoryHint: .isDirectory))
        let standard = url.standardizedFileURL.path(percentEncoded: false)
        return standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }
}

extension OpenRequest {
    /// Brings the app to the front, or starts it, and hands it the request once it is ready.
    public nonisolated(nonsending) func send(
        to folder: URL = Connection.folder, within limit: Duration = .seconds(15), openApp: () throws -> Void
    ) async throws {
        try openApp()
        let end = ContinuousClock.now + limit
        while ContinuousClock.now < end {
            if await Connection.current(in: folder)?.send(self) == true { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Command.Failure(description: "Skein does not answer")
    }
}
