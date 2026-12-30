import Foundation
import SkeinLink

/// Every agent has hooks of its own. The status knows only those of Claude Code, so the others are put in its words.
nonisolated extension Agent {
    /// Nil for a payload that says nothing about the status.
    func event(from payload: Data) throws -> HookEvent? {
        let decoder = JSONDecoder()
        var event: HookEvent? = switch self {
        case .claude: try decoder.decode(HookEvent.self, from: payload)
        case .codex: try decoder.decode(HookEvent.self, from: payload).fromCodex
        case .gemini: try decoder.decode(GeminiPayload.self, from: payload).event
        case .copilot: try decoder.decode(CopilotPayload.self, from: payload).event
        }
        event?.agent = self
        return event
    }
}

private nonisolated extension HookEvent {
    init(_ name: Name, session: String, fill: (inout HookEvent) -> Void = { _ in }) {
        self.init(name: name.rawValue, sessionID: session)
        fill(&self)
    }

    /// Codex has the events of Claude Code. The input of an edit is the whole patch, which is no text to show.
    var fromCodex: HookEvent {
        guard toolName == "apply_patch" else { return self }
        var event = self
        event.toolName = "Edit"
        event.toolInput = nil
        return event
    }
}

/// A hook payload of Gemini CLI 0.46.
private nonisolated struct GeminiPayload: Decodable {
    /// What an approval is about. The fields depend on the type.
    struct Details: Decodable {
        let type: String?
        let command: String?
        let filePath: String?
        let toolName: String?
        let urls: [String]?
    }

    struct Topic: Decodable {
        let title: String?
    }

    let name: String
    let session: String
    let source: String?
    let prompt: String?
    let answer: String?
    let tool: String?
    let input: HookEvent.ToolInput?
    let topic: Topic?
    let notification: String?
    let details: Details?

    private enum CodingKeys: String, CodingKey {
        case name = "hook_event_name"
        case session = "session_id"
        case source, prompt
        case answer = "prompt_response"
        case tool = "tool_name"
        case input = "tool_input"
        case notification = "notification_type"
        case details
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        session = try values.decode(String.self, forKey: .session)
        source = try values.decodeIfPresent(String.self, forKey: .source)
        prompt = try? values.decode(String.self, forKey: .prompt)
        answer = try? values.decode(String.self, forKey: .answer)
        tool = try values.decodeIfPresent(String.self, forKey: .tool)
        input = try values.decodeIfPresent(HookEvent.ToolInput.self, forKey: .input)
        topic = tool == "update_topic" ? try? values.decode(Topic.self, forKey: .input) : nil
        notification = try values.decodeIfPresent(String.self, forKey: .notification)
        details = try? values.decode(Details.self, forKey: .details)
    }

    var event: HookEvent? {
        switch name {
        case "SessionStart": HookEvent(.sessionStart, session: session) { $0.source = source }
        case "BeforeAgent": HookEvent(.userPromptSubmit, session: session) { $0.prompt = prompt }
        case "BeforeTool":
            HookEvent(.preToolUse, session: session) {
                $0.toolName = toolName
                $0.toolInput = input
                $0.topic = topic?.title
            }
        case "Notification" where notification == "ToolPermission": permission
        case "AfterTool": HookEvent(.postToolUse, session: session) { $0.toolName = toolName }
        case "AfterAgent": HookEvent(.stop, session: session) { $0.lastAnswer = answer }
        case "SessionEnd": HookEvent(.sessionEnd, session: session)
        default: nil
        }
    }

    private var toolName: String? {
        switch tool {
        case "run_shell_command": "Shell"
        case "replace", "write_file": "Edit"
        case "web_fetch": "Web Fetch"
        case "ask_user": "AskUserQuestion"
        case "exit_plan_mode": "ExitPlanMode"
        default: tool
        }
    }

    private var permission: HookEvent? {
        let tool: String
        switch details?.type {
        // The start of the tool has told this already, with the question.
        case "ask_user", "exit_plan_mode": return nil
        case "exec": tool = "Shell"
        case "edit": tool = "Edit"
        case "info": tool = "Web Fetch"
        default: tool = details?.toolName ?? "a tool"
        }
        return HookEvent(.permissionRequest, session: session) {
            $0.toolName = tool
            $0.toolInput = HookEvent.ToolInput(
                command: details?.command, filePath: details?.filePath, url: details?.urls?.first
            )
        }
    }
}

/// A hook payload of Copilot CLI, written after the documentation of version 1.0.129. Events that are named as in
/// Claude Code have its fields too, except for the notification.
private nonisolated struct CopilotPayload: Decodable {
    let name: String
    let session: String?
    let notificationSession: String?
    let subagent: String?
    let source: String?
    let tool: String?
    let input: HookEvent.ToolInput?
    let notification: String?
    let message: String?
    let isRecoverable: Bool?

    private enum CodingKeys: String, CodingKey {
        case name = "hook_event_name"
        case session = "session_id"
        case notificationSession = "sessionId"
        case subagent = "agent_id"
        case source
        case tool = "tool_name"
        case input = "tool_input"
        case notification = "notification_type"
        case message
        case isRecoverable = "recoverable"
    }

    var event: HookEvent? {
        guard let session = session ?? notificationSession else { return nil }
        switch name {
        case "SessionStart":
            // "new" is another session in the same place, as after "/clear" in Claude Code.
            return HookEvent(.sessionStart, session: session) { $0.source = source == "new" ? "clear" : source }
        case "UserPromptSubmit":
            return HookEvent(.userPromptSubmit, session: session)
        case "PreToolUse":
            return HookEvent(.preToolUse, session: session) {
                $0.agentID = subagent
                $0.toolName = tool == "ask_user" ? "AskUserQuestion" : tool
                $0.toolInput = input
            }
        case "Notification" where ["permission_prompt", "elicitation_dialog"].contains(notification):
            return HookEvent(.notification, session: session) {
                $0.notificationType = "elicitation_dialog"
                $0.message = message
            }
        case "PostToolUse" where subagent == nil, "PostToolUseFailure" where subagent == nil:
            // The notification did not name the tool, so the end of any tool answers it.
            return HookEvent(.notification, session: session) { $0.notificationType = "elicitation_complete" }
        case "ErrorOccurred" where subagent == nil && isRecoverable == false:
            return HookEvent(.stopFailure, session: session)
        case "Stop":
            return HookEvent(.stop, session: session)
        case "SessionEnd":
            return HookEvent(.sessionEnd, session: session)
        default:
            return nil
        }
    }
}
