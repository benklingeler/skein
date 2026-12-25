import Foundation

/// What the Claude Code session in a pane is doing.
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
    }

    var phase: Phase
    var since: Date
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
            return current.moved(to: .waiting(request(for: event.toolName)), now: now)
        case .preToolUse:
            return afterToolStart(current, event: event, now: now)
        case .postToolUse, .postToolUseFailure:
            return afterToolEnd(current, event: event, now: now)
        case .notification:
            return afterNotification(current, event: event, now: now)
        case .stop:
            return current.moved(to: .finished, now: now)
        case .stopFailure:
            return current.moved(to: .failed(failureText(event.error)), now: now)
        case .interrupt:
            return current.moved(to: .idle, now: now)
        case .sessionEnd:
            return nil
        }
    }

    /// Hooks stay silent between an approval and the end of the tool, but Claude's title spinner runs again.
    func afterTitleSpinnerStarted(now: Date) -> AgentStatus {
        guard case .waiting = phase else { return self }
        return Optional(self).moved(to: .working, now: now)
    }

    private static func afterToolStart(_ current: AgentStatus?, event: HookEvent, now: Date) -> AgentStatus? {
        switch request(for: event.toolName) {
        case .question, .plan:
            return current.moved(to: .waiting(request(for: event.toolName)), now: now)
        case .permission, .input:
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
            return current.moved(to: .waiting(.input), now: now)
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
    func moved(to phase: AgentStatus.Phase, now: Date) -> AgentStatus {
        guard let self, self.phase == phase else { return AgentStatus(phase: phase, since: now) }
        return self
    }
}
