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

    /// The same command ran twice and ended differently.
    @Test func theResultStandsNextToTheCommand() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let (session, shell) = (harness.pane.session, harness.pane.shell)
        func run(_ command: String, ends: Bool = true) async throws {
            let count = harness.finishedCommands
            harness.type(command)
            harness.press(.return)
            if ends { try await harness.wait { harness.finishedCommands > count && shell.isAtPrompt } }
        }
        try await run("PS1='~ > '; code=0")
        // Fails where the number was 0.
        let command = "seq 1 300; ((code++))"
        try await run(command)
        try await run(command)
        let pinned = PinnedCommand(pane: harness.pane)
        session.scroll(toRow: 150)
        try await harness.wait { pinned.command == command && pinned.record?.exitCode == 1 }
        #expect(pinned.record?.shortResult == "Exit 1")
        session.scroll(toRow: 450)
        try await harness.wait { pinned.command == command && pinned.record?.exitCode == 0 }

        try await run("seq 1 300; read", ends: false)
        try await harness.wait { session.display.scroll.total > 900 }
        session.scroll(toRow: 750)
        try await harness.wait { pinned.command == "seq 1 300; read" }
        #expect(pinned.record == nil)
        harness.press(.return)
        // The key goes to the end of the text.
        try await harness.wait { shell.isAtPrompt && pinned.command == nil }
        session.scroll(toRow: 750)
        try await harness.wait { pinned.command == "seq 1 300; read" && pinned.record?.exitCode == 0 }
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

    @Test func aCommandThatTheShellTellsLateIsPinned() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let (session, shell) = (harness.pane.session, harness.pane.shell)
        harness.type("setopt histignorespace; PS1='~ > '")
        harness.press(.return)
        try await harness.wait { shell.last != nil && shell.isAtPrompt }
        // The space keeps the command from the app.
        harness.type(" seq 1 300")
        harness.press(.return)
        try await harness.wait { session.display.scroll.total > 300 && shell.isAtPrompt }
        let pinned = PinnedCommand(pane: harness.pane)
        session.scroll(toRow: 150)
        try await harness.wait { session.display.scroll.offset == 150 }
        try await Task.sleep(for: .milliseconds(500))
        #expect(pinned.command == nil)
        _ = shell.received(.started(command: "seq 1 300", prompt: "~ > "))
        try await harness.wait { pinned.command == "seq 1 300" }
    }

    @Test func theTextAboveIsKnownInEachRow() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let line = String(repeating: "grün   \u{1F600} 漢字  ", count: 30)
        harness.type("for i in {1..20}; do echo; echo \"$i \(line)\"; printf '%200s\\n' x; done")
        harness.press(.return)
        let session = harness.pane.session
        try await harness.wait { harness.pane.shell.last != nil && session.display.scroll.total > 100 }
        try await harness.wait { harness.pane.shell.isAtPrompt }
        var last = 0
        for row in 1 ..< session.display.scroll.total - session.display.scroll.visible {
            session.scroll(toRow: row)
            try await harness.wait { session.display.scroll.offset == row }
            let above = try #require(session.textAbove(next: 3), "row \(row)")
            #expect(above.text.utf8.count >= last && session.text.hasPrefix(above.text))
            last = above.text.utf8.count
        }
        #expect(last > 0)
    }

    /// Its last line often changes while the app reads the text.
    @Test func theCommandOfAProgressLineIsPinned() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("PS1='~ > '")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.isAtPrompt }
        let command = "seq 1 300; while :; do printf \"\\r$RANDOM\"; done"
        harness.type(command)
        harness.press(.return)
        let session = harness.pane.session
        try await harness.wait { session.display.scroll.total > 300 }
        let pinned = PinnedCommand(pane: harness.pane)
        for row in 100 ..< 130 {
            session.scroll(toRow: row)
            try await harness.wait { pinned.command == command }
            session.scroll(toRow: 0)
            try await harness.wait { pinned.command == nil }
        }
    }
}
