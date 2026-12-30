import Foundation
import SkeinLink

/// The fields of a Claude Code hook payload that the status needs. Those of other agents are translated to it.
nonisolated struct HookEvent: Decodable, Equatable, Sendable {
    enum Name: String, CaseIterable, Sendable {
        case sessionStart = "SessionStart"
        case userPromptSubmit = "UserPromptSubmit"
        case preToolUse = "PreToolUse"
        case permissionRequest = "PermissionRequest"
        case postToolUse = "PostToolUse"
        case postToolUseFailure = "PostToolUseFailure"
        case notification = "Notification"
        case taskCreated = "TaskCreated"
        case taskCompleted = "TaskCompleted"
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
    var toolInput: ToolInput?
    var message: String?
    var lastAnswer: String?
    var backgroundTasks: [BackgroundTask]?
    var taskID: String?
    var taskSubject: String?
    var agent = Agent.claude
    /// Only from an agent whose window title does not say what the session is about.
    var prompt: String?
    /// What the agent says it does now.
    var topic: String?

    enum CodingKeys: String, CodingKey {
        case name = "hook_event_name"
        case sessionID = "session_id"
        case agentID = "agent_id"
        case toolName = "tool_name"
        case source
        case notificationType = "notification_type"
        case error
        case toolInput = "tool_input"
        case message
        case lastAnswer = "last_assistant_message"
        case backgroundTasks = "background_tasks"
        case taskID = "task_id"
        case taskSubject = "task_subject"
    }

    /// Something that goes on after the turn ended.
    struct BackgroundTask: Decodable, Equatable, Sendable {
        var type: String?
        var status: String?

        /// Claude continues by itself when an agent is done. A shell can be a server that never ends.
        var isRunningAgent: Bool { status == "running" && (type == "subagent" || type == "workflow") }
    }

    /// What a tool is asked to do. Every tool has fields of its own, so one that does not fit is left out.
    struct ToolInput: Decodable, Equatable, Sendable {
        var command: String?
        var filePath: String?
        var url: String?
        var question: String?
        var taskID: String?
        var status: String?

        private enum CodingKeys: String, CodingKey {
            case command, url, status, questions
            case filePath = "file_path"
            case taskID = "taskId"
        }

        private struct Question: Decodable {
            let question: String
        }

        init(
            command: String? = nil, filePath: String? = nil, url: String? = nil, question: String? = nil,
            taskID: String? = nil, status: String? = nil
        ) {
            self.command = command
            self.filePath = filePath
            self.url = url
            self.question = question
            self.taskID = taskID
            self.status = status
        }

        init(from decoder: any Decoder) throws {
            guard let values = try? decoder.container(keyedBy: CodingKeys.self) else { return }
            command = try? values.decode(String.self, forKey: .command)
            filePath = try? values.decode(String.self, forKey: .filePath)
            url = try? values.decode(String.self, forKey: .url)
            question = (try? values.decode([Question].self, forKey: .questions))?.first?.question
            taskID = try? values.decode(String.self, forKey: .taskID)
            status = try? values.decode(String.self, forKey: .status)
        }

        /// The part that tells the user what an approval is about.
        var summary: String? {
            question ?? command ?? filePath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? url
        }
    }
}
