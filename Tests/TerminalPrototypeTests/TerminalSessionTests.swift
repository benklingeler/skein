import AppKit
import Foundation
import Testing
@testable import TerminalPrototype

/// Types into the user's real zsh.
@Suite(.serialized)
struct TerminalSessionTests {
    @Test func theShellLoadsBothIntegrations() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let output = try await harness.output(of: "print -r -- $TERM $+functions[claude] $+functions[_ghostty_precmd]")
        #expect(output == "xterm-ghostty 1 1")
        #expect(try await harness.output(of: "print -r -- ${ZDOTDIR-unset}") == "unset")
    }

    @Test func programsSeeATerminalWithTrueColor() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let output = try await harness.output(of: "print -r -- $COLORTERM ${NO_COLOR-unset} $TERM_PROGRAM")
        #expect(output == "truecolor unset ghostty", "\(output)")
    }

    /// Draws full rows of one color and looks at the middle of the frame.
    @Test func trueColorIsDrawn() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("clear; printf '\\e[48;2;200;80;40m%*s\\e[0m' $((COLUMNS * (LINES - 3))) ''")
        harness.press(.return)
        try await Task.sleep(for: .seconds(1))
        let color = try #require(try harness.picture().colorAt(x: 0.5, y: 0.5)?.usingColorSpace(.sRGB))
        #expect(abs(color.redComponent * 255 - 200) < 8)
        #expect(abs(color.greenComponent * 255 - 80) < 8)
        #expect(abs(color.blueComponent * 255 - 40) < 8)
    }

    @Test func theFolderFollowsTheShell() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("cd /usr/share")
        harness.press(.return)
        try await harness.wait { harness.pane.directory == "/usr/share" }
    }

    /// Without a session end from Claude, the prompt coming back clears the status.
    @Test func aFinishedCommandClearsTheStatus() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.pane.received(HookEvent(name: "UserPromptSubmit", sessionID: "s"), isWatched: false)
        #expect(harness.pane.agent?.phase == .working)
        _ = try await harness.output(of: "true")
        try await harness.wait { harness.pane.agent == nil }
    }

    @Test func aGermanKeyboardTypesEverySpecialCharacter() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        #expect(try await harness.output(of: "print -r -- '@[]{}|\\~€üöäßÜzy'") == "@[]{}|\\~€üöäßÜzy")
    }

    @Test func pastedTextArrivesUnchanged() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let text = "Grüße, \"quotes\" & $HOME 日本語 👋"
        let file = harness.folder.appending(path: "pasted")
        harness.type("cat > \(file.path)")
        harness.press(.return)
        // zsh marks pastes until cat has started, which creates the file.
        try await harness.wait { FileManager.default.fileExists(atPath: file.path) }
        harness.paste(text)
        harness.press(.return)
        harness.press(.endOfInput)
        try await harness.wait { (try? Data(contentsOf: file))?.isEmpty == false }
        #expect(try String(contentsOf: file, encoding: .utf8) == text + "\n")
    }

    @Test func resizingReachesTheShell() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let wide = try await harness.output(of: "print -r -- $COLUMNS $LINES")
        harness.resize(to: NSSize(width: 480, height: 300))
        try await Task.sleep(for: .milliseconds(300))
        let narrow = try await harness.output(of: "print -r -- $COLUMNS $LINES")
        let sizes = [wide, narrow].map { $0.split(separator: " ").compactMap { Int($0) } }
        #expect(sizes[0][0] > sizes[1][0])
        #expect(sizes[0][1] > sizes[1][1])
    }

    @Test func leavingTheShellClosesThePane() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("exit")
        harness.press(.return)
        try await harness.wait { harness.hasExited }
    }
}
