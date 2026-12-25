import Foundation

/// A coding agent for the command line whose sessions the app can follow.
public enum Agent: String, CaseIterable, Codable, Sendable {
    case claude, gemini, codex, copilot

    /// The name of its command.
    public var program: String { rawValue }

    public var name: String {
        switch self {
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .codex: "Codex"
        case .copilot: "Copilot"
        }
    }

    /// What to type to continue a session.
    public func resumeCommand(for session: UUID) -> String {
        let id = session.uuidString.lowercased()
        return switch self {
        case .claude, .gemini: "\(program) --resume \(id)"
        case .codex: "codex resume \(id)"
        case .copilot: "copilot --resume=\(id)"
        }
    }
}
