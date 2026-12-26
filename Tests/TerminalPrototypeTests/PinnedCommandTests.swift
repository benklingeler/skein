import Testing
@testable import TerminalPrototype

/// In a real terminal with a real shell.
@Suite(.serialized)
struct PinnedCommandTests {
    @Test(arguments: ["PS1='~ > '", "setopt promptsubst; PS1=$'\\n$(echo folder)\\n%% '"])
    func theCommandStaysInViewWhileItsOutputIsScrolled(prompt: String) async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let (session, shell) = (harness.pane.session, harness.pane.shell)
        func run(_ command: String) async throws {
            harness.type(command)
            harness.press(.return)
            try await harness.wait { shell.last?.record.command == command && shell.isAtPrompt }
        }
        try await run(prompt)
        try await run("seq 1 300")
        try await run("seq 1001 1300")
        try await harness.wait { session.display.scroll.total > 600 }

        let pinned = PinnedCommand(pane: harness.pane)
        #expect(pinned.command == nil)
        session.scroll(toRow: session.display.scroll.total - 200)
        try await harness.wait { pinned.command == "seq 1001 1300" }
        session.scroll(toRow: 150)
        try await harness.wait { pinned.command == "seq 1 300" }

        pinned.goToCommand()
        try await harness.wait { pinned.command == nil && session.display.scroll.offset < 20 }
        session.scroll(toRow: 150)
        try await harness.wait { pinned.command == "seq 1 300" }
        harness.pane.settings.pinsCommand = false
        try await harness.wait { pinned.command == nil }
        harness.pane.settings.pinsCommand = true
        try await harness.wait { pinned.command == "seq 1 300" }
        session.scroll(toRow: session.display.scroll.total)
        try await harness.wait { pinned.command == nil }
    }

    @Test func aRunningCommandIsPinnedToo() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("PS1='~ > '")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.isAtPrompt }
        harness.type("for i in {1..5000}; do echo $i; sleep 0.01; done")
        harness.press(.return)
        let session = harness.pane.session
        try await harness.wait { session.display.scroll.total > 150 }
        let pinned = PinnedCommand(pane: harness.pane)
        session.scroll(toRow: 60)
        try await harness.wait { pinned.command == "for i in {1..5000}; do echo $i; sleep 0.01; done" }
        harness.press(.endOfInput)
    }
}
