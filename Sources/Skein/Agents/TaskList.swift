import Foundation

/// The tasks Claude keeps for a longer job, as far as its hooks tell.
struct TaskList: Equatable {
    private var subjects: [String: String] = [:]
    private var done: Set<String> = []
    private var current: String?

    /// "2/5 Fix the login", or nil without tasks.
    var label: String? {
        guard !subjects.isEmpty else { return nil }
        guard let subject = current.flatMap({ subjects[$0] }) else {
            return "\(done.count) of \(subjects.count) tasks done"
        }
        return subjects.count == 1 ? subject : "\(done.count)/\(subjects.count) \(subject)"
    }

    mutating func received(_ event: HookEvent) {
        switch HookEvent.Name(rawValue: event.name) {
        case .sessionStart where event.source != "compact", .sessionEnd:
            self = TaskList()
        case .userPromptSubmit where done.count == subjects.count:
            self = TaskList()
        case .taskCreated:
            if let id = event.taskID { subjects[id] = event.taskSubject }
        case .taskCompleted:
            if let id = event.taskID { move(id, to: "completed") }
        case .postToolUse where event.toolName == "TaskUpdate":
            if let id = event.toolInput?.taskID, let status = event.toolInput?.status { move(id, to: status) }
        default:
            break
        }
    }

    private mutating func move(_ id: String, to status: String) {
        // Tasks from before a resume are unknown, because the hooks do not name them again.
        guard subjects[id] != nil else { return }
        if status == "in_progress" { current = id } else if current == id { current = nil }
        if status == "completed" { done.insert(id) } else { done.remove(id) }
        if status == "deleted" { subjects[id] = nil }
    }
}
