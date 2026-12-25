import Foundation
import Testing
@testable import TerminalPrototype

struct AgentStatusTests {
    private let start = Date(timeIntervalSince1970: 0)

    private func event(
        _ name: HookEvent.Name, tool: String? = nil, agent: String? = nil, source: String? = nil,
        notification: String? = nil, error: String? = nil
    ) -> HookEvent {
        HookEvent(
            name: name.rawValue, sessionID: "s", agentID: agent, toolName: tool, source: source,
            notificationType: notification, error: error
        )
    }

    private func phase(after events: HookEvent...) -> AgentStatus.Phase? {
        events.reduce(nil) { AgentStatus.next(after: $0, event: $1, now: start) }?.phase
    }

    @Test func aTurnGoesFromReadyToWorkingToFinished() {
        #expect(phase(after: event(.sessionStart, source: "startup")) == .idle)
        #expect(phase(after: event(.sessionStart), event(.userPromptSubmit)) == .working)
        #expect(phase(after: event(.userPromptSubmit), event(.preToolUse, tool: "Read")) == .working)
        #expect(phase(after: event(.userPromptSubmit), event(.stop)) == .finished)
    }

    @Test func aPermissionRequestWaitsUntilThatToolIsDone() {
        let asked = [event(.preToolUse, tool: "Bash"), event(.permissionRequest, tool: "Bash")]
        #expect(phase(after: asked[0], asked[1]) == .waiting(.permission(tool: "Bash")))
        #expect(phase(after: asked[0], asked[1], event(.postToolUse, tool: "Bash")) == .working)
    }

    @Test func aParallelToolDoesNotHideAPermissionRequest() {
        let waiting = AgentStatus.Phase.waiting(.permission(tool: "Bash"))
        let asked = event(.permissionRequest, tool: "Bash")
        #expect(phase(after: asked, event(.preToolUse, tool: "Read")) == waiting)
        #expect(phase(after: asked, event(.postToolUse, tool: "Read")) == waiting)
    }

    @Test func questionsAndPlansWait() {
        #expect(phase(after: event(.preToolUse, tool: "AskUserQuestion")) == .waiting(.question))
        #expect(phase(after: event(.preToolUse, tool: "ExitPlanMode")) == .waiting(.plan))
        #expect(phase(after: event(.notification, notification: "elicitation_dialog")) == .waiting(.input))
    }

    @Test func aBackgroundSubagentDoesNotReopenAFinishedTurn() {
        let done = [event(.userPromptSubmit), event(.stop)]
        #expect(phase(after: done[0], done[1], event(.preToolUse, tool: "Read", agent: "x")) == .finished)
        #expect(phase(after: done[0], done[1], event(.postToolUse, tool: "Read", agent: "x")) == .finished)
        #expect(phase(after: done[0], done[1], event(.permissionRequest, tool: "Bash", agent: "x"))
            == .waiting(.permission(tool: "Bash")))
    }

    @Test func compactingKeepsTheTurnRunning() {
        #expect(phase(after: event(.userPromptSubmit), event(.sessionStart, source: "compact")) == .working)
        #expect(phase(after: event(.stop), event(.sessionStart, source: "clear")) == .idle)
    }

    @Test func failuresInterruptsAndTheEndOfTheSession() {
        #expect(phase(after: event(.stopFailure, error: "rate_limit")) == .failed("Usage limit reached"))
        #expect(phase(after: event(.stopFailure, error: "new_code")) == .failed("Stopped with an error"))
        #expect(phase(after: event(.userPromptSubmit), event(.interrupt)) == .idle)
        #expect(phase(after: event(.userPromptSubmit), event(.sessionEnd)) == nil)
    }

    @Test func unknownEventsChangeNothing() {
        let working = AgentStatus(phase: .working, since: start)
        let unknown = HookEvent(name: "SomethingNew", sessionID: "s")
        #expect(AgentStatus.next(after: working, event: unknown, now: start) == working)
    }

    @Test func theClockStartsOnlyWhenThePhaseChanges() {
        let working = AgentStatus(phase: .working, since: start)
        let later = start.addingTimeInterval(60)
        #expect(AgentStatus.next(after: working, event: event(.preToolUse, tool: "Read"), now: later)?.since == start)
        #expect(AgentStatus.next(after: working, event: event(.stop), now: later)?.since == later)
    }

    @Test func aSpinnerInTheTitleEndsWaiting() {
        let waiting = AgentStatus(phase: .waiting(.permission(tool: "Bash")), since: start)
        #expect(waiting.afterTitleSpinnerStarted(now: start).phase == .working)
        let finished = AgentStatus(phase: .finished, since: start)
        #expect(finished.afterTitleSpinnerStarted(now: start) == finished)
    }

    @Test func aFinishedTurnNeedsAttentionUntilSeen() {
        var status = AgentStatus(phase: .finished, since: start)
        #expect(status.needsAttention)
        status.isSeen = true
        #expect(!status.needsAttention)
        #expect(AgentStatus(phase: .waiting(.plan), since: start, isSeen: true).needsAttention)
    }

    @Test func titlesLoseClaudesStatusSymbol() {
        #expect(TerminalTitle("✳ Fix the login page").text == "Fix the login page")
        #expect(!TerminalTitle("✳ Fix the login page").showsSpinner)
        #expect(TerminalTitle("⠐ Fix the login page").text == "Fix the login page")
        #expect(TerminalTitle("⠐ Fix the login page").showsSpinner)
        #expect(TerminalTitle("◐ Fix the login page") == TerminalTitle("◑ Fix the login page"))
        #expect(TerminalTitle("◑ Fix the login page").showsSpinner)
        #expect(TerminalTitle("~/Code").text == "~/Code")
        #expect(TerminalTitle("").text == "")
    }
}
