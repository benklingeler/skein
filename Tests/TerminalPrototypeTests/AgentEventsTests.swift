import Foundation
import SkeinLink
import Testing
@testable import TerminalPrototype

struct AgentEventsTests {
    private let pane = Pane(
        id: UUID(), directory: "/tmp", session: TerminalSession(directory: "/tmp", environment: [:])
    )
    private let id = "edfc2004-5ac2-4e85-bf2d-fcd0444a1a83"
    private var session: UUID? { UUID(uuidString: id) }

    private func send(_ name: String, from agent: Agent, _ fields: String = "") throws {
        let payload = #"{"hook_event_name":"\#(name)","session_id":"\#(id)"\#(fields.isEmpty ? "" : ",")\#(fields)}"#
        if let event = try agent.event(from: Data(payload.utf8)) { pane.received(event, isWatched: false) }
    }

    private var phase: AgentStatus.Phase? { pane.agent?.phase }

    /// With the payloads and titles that Gemini CLI 0.46 sent.
    @Test func geminiGoesThroughATurn() throws {
        pane.titleChanged(to: "gemini")
        pane.titleChanged(to: "◇  Ready (work)          ")
        try send("SessionStart", from: .gemini, #""source":"startup""#)
        #expect(phase == .idle)
        #expect(pane.resumable == nil)
        #expect(pane.title == "gemini")

        pane.titleChanged(to: "✦  Working… (work)")
        try send("BeforeAgent", from: .gemini, #""prompt":"Fix the login\nand test it""#)
        #expect(phase == .working)
        #expect(pane.title == "Fix the login")
        #expect(pane.resumable == session.map { AgentSession(agent: .gemini, id: $0) })

        try send(
            "BeforeTool", from: .gemini,
            #""tool_name":"update_topic","tool_input":{"title":"Fixing the redirect","summary":"It is wrong"}"#
        )
        #expect(pane.statusText() == "Fixing the redirect")

        try send("BeforeTool", from: .gemini, #""tool_name":"run_shell_command","tool_input":{"command":"touch a"}"#)
        try send(
            "Notification", from: .gemini,
            #""notification_type":"ToolPermission","message":"m","details":{"type":"exec","command":"touch a"}"#
        )
        #expect(phase == .waiting(.permission(tool: "Shell")))
        #expect(pane.agent?.detail == "touch a")
        pane.titleChanged(to: "✋  Action Required (work)")
        #expect(pane.agent?.isStuck == true)
        pane.titleChanged(to: "✦  Working… (work)")
        #expect(phase == .working)
        try send("AfterTool", from: .gemini, #""tool_name":"run_shell_command","tool_response":{"llmContent":"x"}"#)

        try send(
            "BeforeTool", from: .gemini,
            #""tool_name":"ask_user","tool_input":{"questions":[{"question":"Tea or coffee?"}]}"#
        )
        try send(
            "Notification", from: .gemini,
            #""notification_type":"ToolPermission","message":"m","details":{"type":"ask_user","title":"Ask User"}"#
        )
        #expect(phase == .waiting(.question))
        #expect(pane.agent?.detail == "Tea or coffee?")
        try send("AfterTool", from: .gemini, #""tool_name":"ask_user""#)
        #expect(phase == .working)

        try send("AfterAgent", from: .gemini, #""prompt":"Fix the login","prompt_response":"**Done.**\nMore""#)
        pane.titleChanged(to: "◇  Ready (work)")
        #expect(phase == .finished)
        #expect(pane.agent?.detail == "Done.")
        #expect(pane.note == nil)
        try send("BeforeAgent", from: .gemini, #""prompt":"yes""#)
        #expect(pane.title == "Fix the login")
        try send("SessionEnd", from: .gemini, #""reason":"exit""#)
        #expect(pane.agent == nil)
        #expect(pane.resumable == nil)
    }

    @Test func geminiIsReadyAgainAfterAnInterruptedTurn() throws {
        try send("BeforeAgent", from: .gemini, #""prompt":"Count""#)
        pane.titleChanged(to: "✦  Working… (work)")
        pane.titleChanged(to: "◇  Ready (work)")
        #expect(phase == .idle)
    }

    @Test(arguments: [
        (#"{"type":"edit","filePath":"/tmp/a.txt","fileName":"a.txt"}"#, "Edit", "/tmp/a.txt"),
        (#"{"type":"info","urls":["https://example.com"]}"#, "Web Fetch", "https://example.com"),
        (#"{"type":"mcp","serverName":"calendar","toolName":"list_events"}"#, "list_events", nil),
        (#"{"type":"later"}"#, "a tool", nil),
    ] as [(String, String, String?)])
    func geminiAsksForEveryKindOfTool(details: String, tool: String, detail: String?) throws {
        try send("BeforeAgent", from: .gemini)
        try send("Notification", from: .gemini, #""notification_type":"ToolPermission","details":\#(details)"#)
        #expect(phase == .waiting(.permission(tool: tool)))
        #expect(pane.agent?.detail == detail)
    }

    /// The spinner of Codex goes on while its hook runs, so it does not mean an answer yet.
    @Test func codexWaitsUntilItsSpinnerStartsAgain() throws {
        try send("SessionStart", from: .codex, #""source":"startup""#)
        try send("UserPromptSubmit", from: .codex, #""prompt":"Fix it""#)
        pane.titleChanged(to: "⠋ Fix the login | site")
        try send("PermissionRequest", from: .codex, #""tool_name":"Bash","tool_input":{"command":"git push"}"#)
        pane.titleChanged(to: "⠙ Fix the login | site")
        #expect(phase == .waiting(.permission(tool: "Bash")))
        pane.titleChanged(to: "[ ! ] Action Required | Fix the login | site")
        pane.titleChanged(to: "[ . ] Action Required | Fix the login | site")
        #expect(pane.title == "Fix the login | site")
        #expect(pane.agent?.detail == "git push")
        pane.titleChanged(to: "⠹ Fix the login | site")
        #expect(phase == .working)
        try send(
            "PermissionRequest", from: .codex,
            #""tool_name":"apply_patch","tool_input":{"command":"*** Begin Patch"}"#
        )
        #expect(phase == .waiting(.permission(tool: "Edit")))
        #expect(pane.agent?.detail == nil)
        try send("PostToolUse", from: .codex, #""tool_name":"apply_patch""#)
        #expect(phase == .working)
        try send("Stop", from: .codex, #""last_assistant_message":"Pushed.""#)
        #expect(phase == .finished)
        #expect(pane.agent?.detail == "Pushed.")
        try send("UserPromptSubmit", from: .codex)
        try send("Interrupt", from: .codex)
        #expect(phase == .idle)
        #expect(pane.agentKind == .codex)
    }

    @Test func copilotGoesThroughATurn() throws {
        try send("SessionStart", from: .copilot, #""source":"new""#)
        try send("UserPromptSubmit", from: .copilot, #""prompt":"Fix it""#)
        try send("PreToolUse", from: .copilot, #""tool_name":"Bash","tool_input":{"command":"git push"}"#)
        #expect(phase == .working)
        let notification = #"{"hook_event_name":"Notification","sessionId":"\#(id)","message":"Run git push?""#
        for type in ["permission_prompt", "shell_completed"] {
            let payload = notification + #","notification_type":"\#(type)"}"#
            if let event = try Agent.copilot.event(from: Data(payload.utf8)) { pane.received(event, isWatched: false) }
        }
        #expect(phase == .waiting(.input))
        #expect(pane.agent?.detail == "Run git push?")
        try send("PostToolUse", from: .copilot, #""tool_name":"Bash""#)
        #expect(phase == .working)

        let error = #""error":{"name":"E","message":"m"},"error_context":"model_call""#
        try send("ErrorOccurred", from: .copilot, error + #","recoverable":true"#)
        #expect(phase == .working)
        try send("ErrorOccurred", from: .copilot, error + #","recoverable":false"#)
        #expect(phase == .failed("Stopped with an error"))
        try send("UserPromptSubmit", from: .copilot)
        try send("Stop", from: .copilot, #""stop_reason":"end_turn""#)
        #expect(phase == .finished)
    }

    /// Every hook that is installed says something that the app understands.
    @Test(arguments: [(Agent.gemini, "gemini/hooks/hooks.json"), (.codex, "codex/hooks.json"), (.copilot, "copilot/hooks.json")])
    func theHookFilesFitTheApp(agent: Agent, path: String) throws {
        let data = try Data(contentsOf: PaneHarness.agents.appending(path: path))
        let file = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try #require(file["hooks"] as? [String: [[String: Any]]])
        for (name, groups) in hooks {
            let hook = try #require((groups.first?["hooks"] as? [[String: Any]])?.first ?? groups.first)
            let command = (hook["command"] ?? hook["bash"]) as? String
            #expect(command == #"[ -z "$TERMINAL_SK" ] || "$TERMINAL_SK" hook \#(agent.rawValue) || true"#)
            // "notification" of Copilot reports itself with a capital letter.
            let payload = #"{"hook_event_name":"\#(name.capitalizedFirst)","session_id":"s","recoverable":false,"#
                + #""notification_type":"\#(agent == .gemini ? "ToolPermission" : "permission_prompt")"}"#
            let event = try #require(try agent.event(from: Data(payload.utf8)), "\(name)")
            #expect(HookEvent.Name(rawValue: event.name) != nil, "\(name)")
        }
    }

    @Test func anotherAgentCanFollowInTheSamePane() throws {
        try send("BeforeAgent", from: .gemini, #""prompt":"Fix it""#)
        pane.commandFinished()
        #expect(pane.resumable == nil)
        try send("UserPromptSubmit", from: .claude)
        #expect(pane.agentKind == .claude)
        #expect(pane.resumable?.agent == .claude)
    }

    @Test func resumingIsTypedAsEachAgentWantsIt() throws {
        let session = try #require(session)
        #expect(Agent.allCases.map { $0.resumeCommand(for: session) } == [
            "claude --resume \(id)", "gemini --resume \(id)", "codex resume \(id)", "copilot --resume=\(id)",
        ])
    }

    @Test func aRestoredSessionKeepsItsTitleUntilItRuns() throws {
        try send("BeforeAgent", from: .gemini, #""prompt":"Fix the login""#)
        let saved = try JSONDecoder().decode(Pane.Saved.self, from: JSONEncoder().encode(pane.saved))
        let restored = Pane(saved, session: TerminalSession(directory: "/tmp", environment: [:]))
        #expect(restored.isPaused)
        #expect(restored.resumable == pane.resumable)
        #expect(restored.agentKind == .gemini)
        restored.titleChanged(to: "~/Code")
        restored.titleChanged(to: "gemini --resume \(id)")
        #expect(restored.title == "Fix the login")
        restored.commandFinished()
        restored.titleChanged(to: "~/Code")
        #expect(restored.title == "~/Code")
    }

    /// Files from before there were other agents name none.
    @Test func aSavedSessionWithoutAnAgentIsClaudes() throws {
        let old = #"{"id":"\#(UUID())","directory":"/tmp","title":"t","claudeSession":"\#(id)"}"#
        let saved = try JSONDecoder().decode(Pane.Saved.self, from: Data(old.utf8))
        #expect(saved.session == session.map { AgentSession(agent: .claude, id: $0) })
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
