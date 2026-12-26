import Foundation

/// What a program tells the app about the terminal it runs in.
public enum PaneMessage: Codable, Equatable, Sendable {
    /// What the program is doing right now. An empty text removes it.
    case status(String)
    case notify(String)
}

/// The way from a program in a terminal back to the app. The app hands it over in the environment.
public struct PaneLink: Sendable {
    public enum Variable {
        public static let pane = "TERMINAL_PANE"
        public static let token = "TERMINAL_HOOK_TOKEN"
        public static let address = "TERMINAL_HOOK_URL"
    }

    public static let paneHeader = "x-terminal-pane"
    /// Whose hook it is. Without it, it is Claude's.
    public static let agentHeader = "x-terminal-agent"
    public static let hookPath = "/hook"
    public static let messagePath = "/pane"
    public static let shellPath = "/shell"

    private let address: String
    private let pane: String
    private let token: String

    /// Nil outside of the app's terminals.
    public init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let address = environment[Variable.address], let pane = environment[Variable.pane],
              let token = environment[Variable.token]
        else { return nil }
        self.address = address
        self.pane = pane
        self.token = token
    }

    public func send(_ message: PaneMessage) async throws {
        // A failure can end the script that sent it, so a busy Mac gets more time than for a hook.
        guard await answer(to: try JSONEncoder().encode(message), at: Self.messagePath, timeout: 5) != nil else {
            throw Command.Failure(description: "Skein does not answer")
        }
    }

    /// Passes on the payload of an agent's hook. A lost event must never get in the agent's way.
    public func forward(hook payload: Data, of agent: Agent) async {
        _ = await answer(to: payload, at: Self.hookPath, headers: [Self.agentHeader: agent.rawValue])
    }

    /// Passes on a message of the shell, whose fields end with a zero byte each, and returns the answer.
    public func forward(shell message: Data) async -> Data {
        let fields = message.last == 0 ? message.dropLast() : message
        return await answer(to: Data(fields), at: Self.shellPath) ?? Data()
    }

    private func answer(
        to body: Data, at path: String, headers: [String: String] = [:], timeout: TimeInterval = 1
    ) async -> Data? {
        guard let url = URL(string: address + path) else { return nil }
        let own = [Self.paneHeader: pane, Connection.tokenHeader: token]
        return await url.post(body, headers: own.merging(headers) { own, _ in own }, timeout: timeout)
    }
}

extension URL {
    /// The answer of the app, or nil if it did not take the request.
    func post(_ body: Data, headers: [String: String], timeout: TimeInterval) async -> Data? {
        var request = URLRequest(url: self, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        guard let (answer, response) = try? await URLSession(configuration: .ephemeral).data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, 200 ..< 300 ~= status
        else { return nil }
        return answer
    }
}
