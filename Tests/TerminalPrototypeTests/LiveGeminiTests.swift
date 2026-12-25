import Foundation
import Testing
@testable import TerminalPrototype

/// Runs a real Gemini session in a pane. Uses the signed-in account and the hooks from "sk install gemini", so it
/// only runs when asked: LIVE_GEMINI_FOLDER=<a folder> scripts/test.sh --filter LiveGeminiTests
struct LiveGeminiTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["LIVE_GEMINI_FOLDER"]

    @Test(.enabled(if: folder != nil)) func theStatusFollowsARealSessionAndARestart() async throws {
        let first = try await PaneHarness(directory: Self.folder)
        let prompt = "Create probe.txt with the shell command touch probe.txt. Then ask me with the ask_user tool "
            + "whether I prefer tea or coffee. After my answer, say what I chose and stop."
        first.type("gemini --skip-trust -i '\(prompt)'")
        first.press(.return)

        try await first.wait(seconds: 40) { first.pane.agent?.phase == .waiting(.permission(tool: "Shell")) }
        #expect(first.pane.agent?.detail == "touch probe.txt")
        #expect(first.pane.title.hasPrefix("Create probe.txt"))
        try await Task.sleep(for: .seconds(1))
        first.press(.return)
        try await first.wait(seconds: 30) { first.pane.agent?.phase == .waiting(.question) }
        try await Task.sleep(for: .seconds(1))
        #expect(first.pane.agent?.phase == .waiting(.question))
        first.press(.return)
        try await first.wait(seconds: 30) { first.pane.agent?.phase == .finished }
        try await Task.sleep(for: .seconds(1))
        #expect(first.pane.agent?.phase == .finished)
        print("answer: \(first.pane.agent?.detail ?? "")")
        print("phases: \(first.phases)")
        print("titles: \(first.titles)")
        let session = try #require(first.pane.resumable)
        let title = first.pane.title
        first.quit()

        let second = try await PaneHarness(restarting: first.folder)
        defer { second.close() }
        try await second.wait(seconds: 40) { second.pane.agent?.phase == .idle }
        #expect(second.pane.resumable == session)
        #expect(second.pane.title == title)
        print("titles after the restart: \(second.titles)")
    }
}
