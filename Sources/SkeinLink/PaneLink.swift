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
        guard await post(try JSONEncoder().encode(message), to: Self.messagePath) else {
            throw Command.Failure(description: "Skein does not answer")
        }
    }

    /// Passes on the payload of an agent's hook. A lost event must never get in the agent's way.
    public func forward(hook payload: Data, of agent: Agent) async {
        _ = await post(payload, to: Self.hookPath, headers: [Self.agentHeader: agent.rawValue])
    }

    private func post(_ body: Data, to path: String, headers: [String: String] = [:]) async -> Bool {
        guard let url = URL(string: address + path) else { return false }
        let own = [Self.paneHeader: pane, Connection.tokenHeader: token]
        return await url.post(body, headers: own.merging(headers) { own, _ in own }, timeout: 1)
    }
}

extension URL {
    /// Whether the app took the request.
    func post(_ body: Data, headers: [String: String], timeout: TimeInterval) async -> Bool {
        var request = URLRequest(url: self, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let response = try? await URLSession(configuration: .ephemeral).data(for: request).1
        return (response as? HTTPURLResponse)?.statusCode == 204
    }
}
