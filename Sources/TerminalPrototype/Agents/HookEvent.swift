import Foundation

/// The fields of a Claude Code hook payload that the status needs.
nonisolated struct HookEvent: Decodable, Equatable, Sendable {
    enum Name: String, CaseIterable, Sendable {
        case sessionStart = "SessionStart"
        case userPromptSubmit = "UserPromptSubmit"
        case preToolUse = "PreToolUse"
        case permissionRequest = "PermissionRequest"
        case postToolUse = "PostToolUse"
        case postToolUseFailure = "PostToolUseFailure"
        case notification = "Notification"
        case stop = "Stop"
        case stopFailure = "StopFailure"
        case interrupt = "Interrupt"
        case sessionEnd = "SessionEnd"
    }

    var name: String
    var sessionID: String
    var agentID: String?
    var toolName: String?
    var source: String?
    var notificationType: String?
    var error: String?

    enum CodingKeys: String, CodingKey {
        case name = "hook_event_name"
        case sessionID = "session_id"
        case agentID = "agent_id"
        case toolName = "tool_name"
        case source
        case notificationType = "notification_type"
        case error
    }
}
