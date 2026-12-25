import Foundation
import Testing
@testable import TerminalPrototype

struct PaneStatusTests {
    private let pane = Pane(
        id: UUID(), directory: "/tmp", session: TerminalSession(directory: "/tmp", environment: [:])
    )

    private func send(
        _ name: HookEvent.Name, session: String = "s", source: String? = nil, change: (inout HookEvent) -> Void = { _ in }
    ) {
        var event = HookEvent(name: name.rawValue, sessionID: session)
        event.source = source
        change(&event)
        pane.received(event, isWatched: false)
    }

    private func create(_ id: String, _ subject: String) {
        send(.taskCreated) { $0.taskID = id; $0.taskSubject = subject }
    }

    private func update(_ id: String, to status: String) {
        send(.postToolUse) { $0.toolName = "TaskUpdate"; $0.toolInput = .init(taskID: id, status: status) }
    }

    @Test func theTaskListShowsAsProgress() {
        send(.userPromptSubmit)
        #expect(pane.statusText() == "Working")
        create("1", "Fix the login")
        update("1", to: "in_progress")
        #expect(pane.statusText() == "Fix the login")
        create("2", "Write tests")
        create("3", "Never mind")
        #expect(pane.statusText() == "0/3 Fix the login")
        send(.taskCompleted) { $0.taskID = "1" }
        update("1", to: "completed")
        #expect(pane.statusText() == "1 of 3 tasks done")
        update("3", to: "deleted")
        update("2", to: "in_progress")
        #expect(pane.statusText() == "1/2 Write tests")

        send(.stop)
        #expect(pane.statusText() == "Finished")
        send(.userPromptSubmit)
        #expect(pane.statusText() == "1/2 Write tests")
        update("2", to: "completed")
        send(.stop)
        send(.userPromptSubmit)
        #expect(pane.statusText() == "Working")
    }

    @Test func tasksFromBeforeAResumeAreLeftOut() {
        send(.sessionStart, source: "resume")
        send(.userPromptSubmit)
        update("7", to: "in_progress")
        #expect(pane.statusText() == "Working")
    }

    @Test func aStatusOfClaudeHoldsForItsTurn() {
        send(.userPromptSubmit)
        pane.noteChanged(to: "Migrating, 3 of 12")
        #expect(pane.statusText() == "Migrating, 3 of 12")
        send(.permissionRequest) { $0.toolName = "Bash" }
        #expect(pane.statusText() == "Allow Bash?")
        send(.postToolUse) { $0.toolName = "Bash" }
        #expect(pane.statusText() == "Migrating, 3 of 12")
        send(.stop) { $0.backgroundTasks = [.init(type: "subagent", status: "running")] }
        #expect(pane.statusText() == "Waiting for 1 agent")
    }

    @Test func aStatusOfAScriptEndsWithTheScript() {
        #expect(pane.statusText() == nil)
        pane.noteChanged(to: "Building")
        #expect(pane.statusText() == "Building")
        pane.commandFinished()
        #expect(pane.statusText() == nil)
    }

    @Test func aSessionStartedByClaudeDoesNotTakeOver() throws {
        let outer = UUID().uuidString.lowercased(), inner = UUID().uuidString.lowercased()
        send(.sessionStart, session: outer, source: "startup")
        send(.userPromptSubmit, session: outer)
        send(.sessionStart, session: inner, source: "startup")
        send(.stop, session: inner)
        send(.sessionEnd, session: inner)
        #expect(pane.agent?.phase == .working)
        #expect(pane.claudeSession == UUID(uuidString: outer))

        // "/clear" and "/resume" go on with another session in the same place.
        send(.sessionStart, session: inner, source: "resume")
        send(.userPromptSubmit, session: inner)
        send(.stop, session: inner)
        #expect(pane.agent?.phase == .finished)
        #expect(pane.claudeSession == UUID(uuidString: inner))

        pane.commandFinished()
        send(.sessionStart, session: outer, source: "startup")
        #expect(pane.agent?.phase == .idle)
    }
}
