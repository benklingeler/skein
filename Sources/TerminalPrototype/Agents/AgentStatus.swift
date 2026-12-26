import Foundation

/// What the agent session in a pane is doing.
struct AgentStatus: Equatable {
    enum Phase: Equatable {
        case idle
        case working
        case waiting(Request)
        case finished
        case failed(String)
    }

    enum Request: Equatable {
        case permission(tool: String)
        case question
        case plan
        case input
        /// Of any program, not of an agent.
        case password
    }

    var phase: Phase
    var since: Date
    /// What the approval or question is about, what Claude answered last, or what it still waits for.
    var detail: String?
    var isSeen = false

    var needsAttention: Bool {
        switch phase {
        case .waiting: true
        case .finished, .failed: !isSeen
        case .idle, .working: false
        }
    }

    var isBusy: Bool {
        switch phase {
        case .working, .waiting: true
        case .idle, .finished, .failed: false
        }
    }
}

extension AgentStatus {
    /// The status after a hook event, or nil when the session ended.
    static func next(after current: AgentStatus?, event: HookEvent, now: Date) -> AgentStatus? {
        guard let name = HookEvent.Name(rawValue: event.name) else { return current }

        switch name {
        case .sessionStart:
            // Compaction restarts the session in the middle of a turn.
            return event.source == "compact" ? current : current.moved(to: .idle, now: now)
        case .userPromptSubmit:
            return current.moved(to: .working, now: now)
        case .permissionRequest:
            return afterRequest(current, event: event, now: now)
        case .preToolUse:
            return afterToolStart(current, event: event, now: now)
        case .postToolUse, .postToolUseFailure:
            return afterToolEnd(current, event: event, now: now)
        case .notification:
            return afterNotification(current, event: event, now: now)
        case .taskCreated, .taskCompleted:
            return current
        case .stop:
            return afterTurn(current, event: event, now: now)
        case .stopFailure:
            return current.moved(to: .failed(failureText(event.error)), now: now)
        case .interrupt:
            return current.moved(to: .idle, now: now)
        case .sessionEnd:
            return nil
        }
    }

    /// Hooks stay silent between an approval and the end of the tool, but the spinner in the title runs again.
    func afterTitleSpinnerStarted(now: Date) -> AgentStatus {
        guard case .waiting = phase else { return self }
        return Optional(self).moved(to: .working, now: now)
    }

    /// Gemini has no hook for a turn that the user or an error stops, but its title says that it is ready.
    func afterTitleShowedReady(now: Date) -> AgentStatus {
        isBusy ? Optional(self).moved(to: .idle, now: now) : self
    }

    private static func afterRequest(_ current: AgentStatus?, event: HookEvent, now: Date) -> AgentStatus {
        current.moved(
            to: .waiting(request(for: event.toolName)), detail: event.toolInput?.summary?.firstLine, now: now
        )
    }

    /// Claude ends its turn while its agents go on, and starts the next one by itself when they are done.
    private static func afterTurn(_ current: AgentStatus?, event: HookEvent, now: Date) -> AgentStatus {
        let agents = event.backgroundTasks?.count(where: \.isRunningAgent) ?? 0
        guard agents == 0 else {
            let detail = "Waiting for \(agents) agent\(agents == 1 ? "" : "s")"
            return current.moved(to: .working, detail: detail, now: now)
        }
        return current.moved(to: .finished, detail: event.lastAnswer?.excerpt, now: now)
    }

    private static func afterToolStart(_ current: AgentStatus?, event: HookEvent, now: Date) -> AgentStatus? {
        switch request(for: event.toolName) {
        case .question, .plan:
            return afterRequest(current, event: event, now: now)
        case .permission, .input, .password:
            // A parallel tool can start while another one still waits for an answer.
            if case .waiting = current?.phase { return current }
            return event.agentID == nil ? current.moved(to: .working, now: now) : current
        }
    }

    private static func afterToolEnd(_ current: AgentStatus?, event: HookEvent, now: Date) -> AgentStatus? {
        if case let .waiting(pending) = current?.phase {
            return pending == request(for: event.toolName) ? current.moved(to: .working, now: now) : current
        }
        // Background subagents keep using tools after the main turn is over.
        return event.agentID == nil ? current.moved(to: .working, now: now) : current
    }

    private static func afterNotification(_ current: AgentStatus?, event: HookEvent, now: Date) -> AgentStatus? {
        switch event.notificationType {
        case "elicitation_dialog", "elicitation_url_dialog":
            return current.moved(to: .waiting(.input), detail: event.message?.firstLine, now: now)
        case "elicitation_complete", "elicitation_response":
            return current.moved(to: .working, now: now)
        default:
            return current
        }
    }

    private static func request(for tool: String?) -> Request {
        switch tool {
        case "AskUserQuestion": .question
        case "ExitPlanMode": .plan
        case let tool?: .permission(tool: tool)
        case nil: .input
        }
    }

    private static func failureText(_ error: String?) -> String {
        switch error {
        case "rate_limit": "Usage limit reached"
        case "authentication_failed", "oauth_org_not_allowed": "Sign-in failed"
        case "billing_error", "account_on_hold": "Billing problem"
        case "server_error": "Server error"
        case "max_output_tokens": "Answer too long"
        case "model_not_found": "Model not found"
        default: "Stopped with an error"
        }
    }
}

private extension AgentStatus? {
    func moved(to phase: AgentStatus.Phase, detail: String? = nil, now: Date) -> AgentStatus {
        guard var next = self, next.phase == phase else {
            return AgentStatus(phase: phase, since: now, detail: detail)
        }
        next.detail = detail
        return next
    }
}
