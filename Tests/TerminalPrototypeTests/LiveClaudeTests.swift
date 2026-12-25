import Foundation
import Testing
@testable import TerminalPrototype

/// Runs a real Claude Code session in a pane. Uses the signed-in account, so it only runs when asked:
/// LIVE_CLAUDE_FOLDER=<a folder Claude Code trusts> scripts/test.sh --filter LiveClaudeTests
/// LIVE_CLAUDE_PICTURES=<folder> also saves what the pane showed.
struct LiveClaudeTests {
    private nonisolated static let environment = ProcessInfo.processInfo.environment
    private nonisolated static let folder = environment["LIVE_CLAUDE_FOLDER"]

    @Test(.enabled(if: folder != nil)) func theStatusFollowsARealSession() async throws {
        let harness = try await PaneHarness(directory: Self.folder)
        defer { harness.close() }
        let prompt = "Ask me with the AskUserQuestion tool whether I prefer tea or coffee. "
            + "After my answer, count from 1 to 40 in words, then stop."
        harness.type("claude --model haiku --permission-mode default '\(prompt)'")
        harness.press(.return)

        try await harness.wait(seconds: 30) { harness.pane.agent?.phase == .working }
        try await harness.wait(seconds: 40) { harness.pane.agent?.phase == .waiting(.question) }
        try await Task.sleep(for: .seconds(2))
        #expect(harness.pane.agent?.phase == .waiting(.question))
        savePicture(of: harness, named: "question")

        harness.press(.return)
        try await harness.wait(seconds: 20) { harness.pane.agent?.phase == .working }
        try await harness.wait(seconds: 40) { harness.pane.agent?.phase == .finished }
        savePicture(of: harness, named: "finished")

        harness.type("/exit")
        try await Task.sleep(for: .milliseconds(500))
        harness.press(.return)
        try await harness.wait(seconds: 15) { harness.pane.agent == nil }
        print("phases: \(harness.phases)")
        print("titles: \(harness.titles)")
    }

    /// Declines the request, so nothing runs.
    @Test(.enabled(if: folder != nil)) func aPermissionRequestWaitsUntilItIsDeclined() async throws {
        let harness = try await PaneHarness(directory: Self.folder)
        defer { harness.close() }
        let command = "mkdir \(harness.folder.path)/never-created"
        harness.type("claude --model haiku --permission-mode default 'Run this with the Bash tool: \(command)'")
        harness.press(.return)

        let waiting = AgentStatus.Phase.waiting(.permission(tool: "Bash"))
        try await harness.wait(seconds: 45) { harness.pane.agent?.phase == waiting }
        harness.forgetTitles()
        try await Task.sleep(for: .seconds(3))
        #expect(harness.pane.agent?.phase == waiting)
        print("titles while waiting: \(harness.titles)")
        savePicture(of: harness, named: "permission")

        harness.press(.escape)
        try await harness.wait(seconds: 20) { harness.pane.agent?.isBusy == false }
        print("phases: \(harness.phases)")
    }

    /// Claude finds the skill of the plugin and may run sk without a question.
    @Test(.enabled(if: folder != nil)) func claudeReportsItsProgress() async throws {
        let harness = try await PaneHarness(directory: Self.folder)
        defer { harness.close() }
        var notices: [String] = []
        harness.store.onNotify = { notices.append($1) }
        let prompt = "Use the skein:tab skill. Show the status \"Probing, 1 of 2\", then send me the notification "
            + "\"Half done\", each with one Bash call. Then count from 1 to 40 in words."
        // An sk installed from an older build would come first.
        harness.type("path=('\(PaneHarness.command.deletingLastPathComponent().path)' $path)")
        harness.press(.return)
        // Claude Code asks once before it uses a skill that brings permissions of its own.
        harness.type(
            "claude --allowedTools 'Skill(skein:tab)' --model haiku --permission-mode default '\(prompt)'"
        )
        harness.press(.return)

        try await harness.wait(seconds: 60) { harness.pane.statusText() == "Probing, 1 of 2" }
        try await harness.wait(seconds: 30) { notices == ["Half done"] }
        try await harness.wait(seconds: 40) { harness.pane.agent?.phase == .finished }
        #expect(harness.pane.note == nil)
        #expect(harness.pane.agent?.detail?.isEmpty == false)
        print("answer: \(harness.pane.agent?.detail ?? "")")
        print("phases: \(harness.phases)")
    }

    /// Quits in the middle of a session and starts again with what was saved.
    @Test(.enabled(if: folder != nil)) func aSessionContinuesAfterARestart() async throws {
        let first = try await PaneHarness(directory: Self.folder)
        first.type("claude --model haiku 'Reply with the word pineapple and nothing else.'")
        first.press(.return)
        try await first.wait(seconds: 45) { first.pane.agent?.phase == .finished }
        let session = try #require(first.pane.claudeSession)
        first.quit()

        let second = try await PaneHarness(restarting: first.folder)
        defer { second.close() }
        try await second.wait(seconds: 30) { second.pane.agent?.phase == .idle }
        try await second.wait(seconds: 5) { second.pane.session.text.contains("pineapple") }
        #expect(second.pane.claudeSession == session)
        savePicture(of: second, named: "continued")
    }

    private func savePicture(of harness: PaneHarness, named name: String) {
        guard let folder = Self.environment["LIVE_CLAUDE_PICTURES"] else { return }
        do {
            try harness.savePicture(to: URL(filePath: folder).appending(path: "\(name).png"))
        } catch {
            print("no picture of \(name): \(error)")
        }
    }
}
