import AppKit
import GhosttyTerminal
import Testing
@testable import TerminalPrototype

@Suite(.serialized)
struct TerminalDisplayTests {
    // MARK: - Progress

    @Test func aProgramShowsHowFarItIs() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let display = harness.pane.session.display

        harness.type("printf '\\e]9;4;1;40\\a'; read -r")
        harness.press(.return)
        try await harness.wait { display.progress == .init(state: .running, fraction: 0.4) }
        #expect(harness.pane.statusText() == "40%")

        // The end of the command takes it back, even if the program did not.
        harness.press(.return)
        try await harness.wait { display.progress == nil }
    }

    @Test func eachStateOfTheProgressHasALabel() {
        let session = TerminalSession(directory: "/", environment: [:])
        func label(_ state: TerminalProgressState, _ percent: Int?) -> String? {
            session.terminalDidReportProgress(state: state, percent: percent)
            return session.display.progress?.label
        }
        #expect(label(.set, 40) == "40%")
        #expect(label(.pause, nil) == "Paused at 40%")
        #expect(label(.error, nil) == "Failed at 40%")
        #expect(label(.set, 400) == "100%")
        #expect(label(.indeterminate, nil) == "Running")
        #expect(label(.error, nil) == "Failed")
        #expect(label(.remove, nil) == nil)
    }

    @Test func theProgressOfAKilledProgramGoesAway() async throws {
        let display = TerminalDisplay()
        display.progressed(to: .init(state: .running, fraction: 0.5), lifetime: .milliseconds(20))
        #expect(display.progress != nil)
        let end = ContinuousClock.now + .seconds(5)
        while display.progress != nil, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(display.progress == nil)
    }

    // MARK: - Scrolling

    @Test func theKnobFollowsTheOutput() {
        let scroll = TerminalDisplay.Scroll(total: 400, offset: 300, visible: 100)
        #expect(scroll.below == 0)
        #expect(PaneScrollbar.knob(for: scroll, height: 400) == (300, 100))
        #expect(PaneScrollbar.row(for: scroll, knobAt: 0, height: 400) == 0)
        #expect(PaneScrollbar.row(for: scroll, knobAt: 150, height: 400) == 150)
        #expect(PaneScrollbar.row(for: scroll, knobAt: 900, height: 400) == 300)
    }

    @Test func theKnobStaysBigEnoughToGrab() {
        let scroll = TerminalDisplay.Scroll(total: 100_000, offset: 99_950, visible: 50)
        let knob = PaneScrollbar.knob(for: scroll, height: 400)
        #expect(knob.height == 28)
        #expect(knob.y == 372)
    }

    @Test func withoutMoreThanFitsThereIsNoKnob() {
        #expect(!TerminalDisplay.Scroll().isPossible)
        #expect(PaneScrollbar.knob(for: .init(total: 40, offset: 0, visible: 40), height: 400) == (0, 0))
    }

    @Test func theTerminalScrollsToARowAndToCommands() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let session = harness.pane.session
        for command in ["seq 1 200", "seq 201 400"] {
            let finished = harness.finishedCommands
            harness.type(command)
            harness.press(.return)
            try await harness.wait { harness.finishedCommands > finished }
        }
        try await harness.wait { session.display.scroll.total > 400 && session.display.scroll.below == 0 }
        let end = session.display.scroll.offset

        session.perform(.previousPrompt)
        try await harness.wait { session.display.scroll.offset < end }
        let second = session.display.scroll.offset
        session.perform(.previousPrompt)
        try await harness.wait { session.display.scroll.offset < second }
        #expect(second - session.display.scroll.offset >= 200)
        session.perform(.nextPrompt)
        try await harness.wait { session.display.scroll.offset == second }

        session.scroll(toRow: 5)
        try await harness.wait { session.display.scroll.offset == 5 }
        // The message of the shell can come after the terminal has shown the end of the command.
        try await harness.wait { harness.pane.shell.lastOutput?.hasSuffix("399\n400") == true }
    }

    /// Keys that come before the prompt are on the screen in front of it.
    @Test(arguments: ["/bin/zsh", "/bin/bash"])
    func typingAheadOfASlowPromptAddsNoPrompt(shell: String) async throws {
        let harness = try await PaneHarness(shell: shell)
        defer { harness.close() }
        let session = harness.pane.session
        // The shell takes its time to tell the app about the command.
        harness.type("_skein_send() { sleep 0.4; }; clear")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        try await Task.sleep(for: .milliseconds(1200))
        harness.type("seq 1 100")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 2 }
        try await Task.sleep(for: .milliseconds(100))
        harness.type("seq 101 200")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 3 && session.text.contains("\n200\n") }
        try await Task.sleep(for: .milliseconds(1200))

        var stops = [session.display.scroll.offset]
        for _ in 0 ..< 2 {
            session.perform(.previousPrompt)
            try await harness.wait { session.display.scroll.offset < stops[stops.count - 1] }
            stops.append(session.display.scroll.offset)
        }
        #expect(stops[1] - stops[2] > 100)
        #expect(stops[2] == 0)
    }

    // MARK: - The menu

    @Test func theMenuLeavesTheClickToAProgramWithTheMouse() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let view = try #require(harness.pane.session.view as? KeyedTerminalView)
        harness.store.makeTerminalMenu = { NSMenu(title: "Ours") }
        #expect(view.onMenu?()?.title == "Ours")

        harness.type("printf '\\e[?1000h'; read -r; printf '\\e[?1000l'")
        harness.press(.return)
        try await harness.wait { view.onMenu?() == nil }
        harness.press(.return)
        try await harness.wait { view.onMenu?() != nil }
    }

    @Test func copyNeedsASelection() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let view = try #require(harness.pane.session.view as? KeyedTerminalView)
        let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        harness.type("echo copy this")
        try await harness.wait { harness.pane.session.text.contains("copy this") }
        #expect(!view.validateMenuItem(copy))
        view.selectAll(nil)
        #expect(view.validateMenuItem(copy))
    }
}

/// Several terminals in one tab.
@Suite(.serialized)
struct SplitCommandTests {
    @Test func aZoomedSplitHasTheWholeWindowUntilTheTabChanges() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let workspace = harness.store.active
        workspace.toggleZoom()
        #expect(workspace.selectedTab?.isZoomed == false)

        harness.store.split(.sideBySide)
        workspace.toggleZoom()
        #expect(workspace.selectedTab?.isZoomed == true)
        harness.store.split(.stacked)
        #expect(workspace.selectedTab?.isZoomed == false)

        workspace.toggleZoom()
        workspace.toggleTypingInAll()
        for pane in workspace.panes.dropFirst() { workspace.remove(pane.id) }
        #expect(workspace.selectedTab?.isZoomed == false)
        #expect(workspace.selectedTab?.typesInAll == false)
    }

    @Test func aSavedTabForgetsTheZoom() throws {
        var tab = Workspace.Tab(tree: .pane(UUID()), focusedPaneID: UUID())
        tab.isZoomed = true
        tab.typesInAll = true
        let saved = try JSONDecoder().decode(Workspace.Tab.self, from: JSONEncoder().encode(tab))
        #expect(!saved.isZoomed)
        #expect(!saved.typesInAll)
        #expect(saved.focusedPaneID == tab.focusedPaneID)
    }

    @Test func typingInAllReachesEveryTerminalOfTheTab() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let workspace = harness.store.active
        harness.store.split(.sideBySide)
        let other = try #require(workspace.panes.first { $0.id != harness.pane.id })
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 700, height: 400), styleMask: [.borderless],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = other.session.view
        window.orderBack(nil)
        defer { window.close() }
        try await harness.wait { other.shell.isAtPrompt }

        harness.type("echo one")
        try await harness.wait { harness.pane.shell.line.hasSuffix("echo one") }
        #expect(other.shell.line == "")

        workspace.toggleTypingInAll()
        harness.type(" two")
        try await harness.wait { harness.pane.shell.line == "echo one two" && other.shell.line == " two" }
        harness.press(.backspace)
        try await harness.wait { harness.pane.shell.line == "echo one tw" && other.shell.line == " tw" }
    }
}
