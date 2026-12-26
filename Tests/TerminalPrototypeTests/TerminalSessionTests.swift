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

    @Test func theUsageShowsWhatRunsInTheTerminal() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let monitor = UsageMonitor { [harness.pane] }
        let reading = Task { await monitor.run() }
        defer { reading.cancel() }
        let server = "import socket,time; s=socket.create_server((\"127.0.0.1\",0)); time.sleep(60)"
        harness.type("python3 -c '\(server)'")
        harness.press(.return)
        // The first reading has no share of the CPU, whenever it happens.
        try await harness.wait {
            monitor.usage[harness.pane.id]?.ports.isEmpty == false && monitor.usage[harness.pane.id]?.cpu != nil
        }

        let usage = try #require(monitor.usage[harness.pane.id])
        #expect(usage.programs.contains { $0.name == "zsh" })
        #expect(usage.ports.count == 1)
        #expect(usage.memory > 1_000_000)
    }

    /// Draws full rows of one color and looks at the middle of the frame.
    @Test func trueColorIsDrawn() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("clear; printf '\\e[48;2;200;80;40m%*s\\e[0m' $((COLUMNS * (LINES - 3))) ''")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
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

    /// Builds a command out of order, which only works when every key moves or deletes as on the rest of the Mac.
    @Test func theMacKeysMoveByWordAndLine() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        try await harness.wait { harness.isEditingLine }
        harness.type("not this")
        harness.press(.backspace, .command)
        harness.type("two > out")
        harness.press(.left, .command)
        harness.type("print -r -- one ")
        harness.press(.right, .command)
        harness.type("; touch done")
        harness.press(.left, .option)
        harness.type("un")
        harness.press(.right, .option)
        harness.type("2 wrong")
        harness.press(.backspace, .option)
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        let files = try FileManager.default.contentsOfDirectory(atPath: harness.folder.path)
        #expect(files.contains("undone2"), "\(files)")
        #expect(!files.contains("wrong"))
        #expect(try String(contentsOf: harness.folder.appending(path: "out"), encoding: .utf8) == "one two\n")
    }

    /// Otherwise every test run would fill the history of whoever runs it.
    @Test func testsStayOutOfTheUsersHistory() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        #expect(try await harness.output(of: "print -r -- $HISTFILE") == harness.folder.appending(path: "history").path)
        // The command that runs is not in the list yet.
        #expect(try await harness.output(of: "fc -l 1 | wc -l").trimmingCharacters(in: .whitespaces) == "1")
    }

    @Test func programsCanNotifyAndRingTheBell() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        var notices: [String] = []
        var bells = 0
        harness.store.onNotification = { notices.append("\($0.id == harness.pane.id) \($1): \($2)") }
        harness.store.onBell = { bells += 1 }
        harness.type("printf '\\e]777;notify;Build;All done\\a'; sleep 0.3; printf '\\a'")
        harness.press(.return)
        try await harness.wait { !notices.isEmpty && bells > 0 }
        #expect(notices == ["true Build: All done"])
    }

    @Test func aRunningProgramIsFoundAndAnIdleShellIsNot() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        #expect(RunningWork(in: [harness.pane]).isEmpty)
        harness.type("sleep 60")
        harness.press(.return)
        // Not for just any program, because the shell may start one of its own for a moment.
        try await harness.wait { RunningWork(in: [harness.pane]).programs == ["sleep"] }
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

    @Test func aFileOpensInTheEditorAtItsLine() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "it's a file \(UUID().uuidString).txt")
        let lines = (1 ... 200).map { "line number \($0)" }.joined(separator: "\n")
        try Data(lines.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let harness = try await PaneHarness(start: .edit(FileReference(path: file.path, line: 150)))
        defer { harness.close() }
        try await harness.wait { harness.pane.session.text.contains("line number 150") }
        #expect(!harness.pane.session.text.contains("line number 20\n"))
        harness.type(":q")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        #expect(try await harness.output(of: "print -r -- ${TERMINAL_FILE-unset}") == "unset")
    }

    /// The sk command of the tests is not in an app and refuses, which is enough to see that it was started.
    @Test func theInstallationRunsInATerminal() async throws {
        let harness = try await PaneHarness(start: .install)
        defer { harness.close() }
        try await harness.wait { harness.pane.session.text.contains("only the sk command inside Skein.app can do this") }
    }

    /// A program that takes mouse clicks itself, as Claude Code does in full screen, needs Shift as well.
    @Test(arguments: [false, true])
    func aClickedPathOpensInANewTab(programTakesClicks: Bool) async throws {
        let mouseMode = programTakesClicks ? "\\e[?1000h\\e[?1006h" : ""
        let modifiers: NSEvent.ModifierFlags = programTakesClicks ? [.command, .shift] : .command
        let harness = try await PaneHarness()
        defer { harness.close() }
        try Data("content".utf8).write(to: harness.folder.appending(path: "notes.txt"))
        let size = try await harness.output(of: "print -r -- $COLUMNS $LINES").split(separator: " ").compactMap { Int($0) }
        harness.type("clear; printf '\(mouseMode)./notes.txt:3\\n'; sleep 5")
        harness.press(.return)
        try await harness.wait { harness.pane.session.text.hasPrefix("./notes.txt:3") }
        try await Task.sleep(for: .milliseconds(200))
        try harness.click(row: 0, column: 4, grid: (size[0], size[1]), modifiers: modifiers)
        try await harness.wait(seconds: 2) { harness.store.active.tabs.count == 2 }
    }

    @Test func theFocusedHalfKeepsTheFocusAfterARestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-focus-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func makeStore() -> WorkspaceStore {
            WorkspaceStore(file: folder.appending(path: "workspaces.json")) { _, directory, _ in
                TerminalSession(directory: directory, environment: [:])
            }
        }
        let store = makeStore()
        store.addTab()
        store.split(.sideBySide)
        let focused = store.active.focusedPaneID
        store.saveForQuit()

        let restarted = makeStore()
        let controller = MainWindowController(store: restarted)
        controller.window?.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        restarted.open(restarted.active)
        controller.showWindow(nil)
        defer { controller.window?.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        #expect(restarted.active.focusedPaneID == focused)
    }

    @Test func leavingTheShellClosesThePane() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        // Ghostty takes a shell that ends within 250 ms for a failed start and keeps its message open.
        try await Task.sleep(for: .milliseconds(500))
        harness.type("exit")
        harness.press(.return)
        try await harness.wait { harness.hasExited }
    }
}
