import AppKit
import Testing
@testable import TerminalPrototype

struct ReadableTextTests {
    private let text = ReadableText("one\ngrün 👍 two\n$ echo", fromCursorRow: "$ echo", column: 4)

    @Test func theCursorIsCountedFromItsRow() {
        #expect(text.string(in: NSRange(location: 0, length: text.cursor)) == "one\ngrün 👍 two\n$ ec")
        // A row that is too long for the window goes on in the next one, without a line break between them.
        let folded = ReadableText("$ abcdefgh", fromCursorRow: "efgh", column: 2)
        #expect(folded.cursor == 8)
        #expect(ReadableText("ab\ncd", fromCursorRow: "ab\ncd", column: 9).cursor == 2)
        #expect(ReadableText("", fromCursorRow: "", column: 3).cursor == 0)
    }

    @Test func linesAreCountedFromZero() {
        #expect(text.line(at: 0) == 0)
        #expect(text.line(at: 4) == 1)
        #expect(text.line(at: text.cursor) == 2)
        #expect(text.string(in: text.range(ofLine: 1)) == "grün 👍 two")
        #expect(text.range(ofLine: 7).location == NSNotFound)
        #expect(text.string(in: text.range(ofLine: 7)) == nil)
        #expect(text.string(in: NSRange(location: 0, length: 999)) == nil)
    }

    @Test func theLastOfEqualTextsIsTheSelectedOne() {
        let text = ReadableText("a\na\n", fromCursorRow: "", column: 0)
        #expect(text.range(ofSelection: "a") == NSRange(location: 2, length: 1))
        #expect(text.range(ofSelection: nil) == NSRange(location: 4, length: 0))
        #expect(text.range(ofSelection: "not here") == NSRange(location: 4, length: 0))
    }
}

/// What other parts of macOS get from a real terminal, and what they give it.
@Suite(.serialized)
struct SelectionTests {
    @Test func voiceOverReadsTheTextAndTheCursor() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let view = try #require(harness.pane.session.view as? KeyedTerminalView)
        // More than the window shows, so rows of the scrollback count too.
        harness.type("PS1='$ '; seq 1 200")
        harness.press(.return)
        try await harness.wait {
            harness.pane.session.text.contains("199\n200\n$") && harness.pane.shell.last != nil
                && harness.pane.shell.takesLines
        }
        harness.type("echo hello")
        harness.press(.left)
        harness.press(.left)

        #expect(view.isAccessibilityElement() && view.accessibilityRole() == .textArea)
        harness.pane.rename(to: "Server")
        #expect(view.accessibilityLabel() == "Terminal, Server")
        try await harness.wait {
            (view.accessibilityValue() as? String)?.contains("200\n$ echo hello") == true
                && view.accessibilityString(for: NSRange(
                    location: max(0, view.accessibilitySelectedTextRange().location - 10), length: 10
                )) == "$ echo hel"
        }
        let line = view.accessibilityInsertionPointLineNumber()
        #expect(view.accessibilityString(for: view.accessibilityRange(forLine: line)) == "$ echo hello")
        #expect(view.accessibilitySelectedText() == nil)
        #expect(view.isAccessibilitySelectorAllowed(#selector(NSView.accessibilityValue)))
        #expect(!view.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilityValue)))
        #expect(!view.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilitySelectedTextRange)))
    }

    @Test func theOutputOfAnEarlierCommandIsSelectedUnderTheMenu() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let view = try #require(harness.pane.session.view as? KeyedTerminalView)
        var opened: [String] = []
        harness.pane.session.onOpenFile = { opened.append($0) }
        for command in ["clear; echo first; echo /etc/hosts", "echo second"] {
            let count = harness.finishedCommands
            harness.type(command)
            harness.press(.return)
            try await harness.wait { harness.finishedCommands > count }
        }
        try await harness.wait { harness.pane.session.text.contains("\nsecond\n") }
        let lines = harness.pane.session.text.split(separator: "\n", omittingEmptySubsequences: false)
        let row = try #require(lines.firstIndex(of: "/etc/hosts"))
        let cell = try #require(harness.pane.session.cursorFrame).height

        // On the path, which a click with Command would open.
        view.selectOutput(at: view.convert(
            NSPoint(x: 30, y: view.bounds.height - 10 - (Double(row) + 0.5) * cell), to: nil
        ))
        #expect(harness.pane.session.selection?.trimmingCharacters(in: .newlines) == "first\n/etc/hosts")
        #expect(opened.isEmpty)
    }

    @Test func aClickMovesTheCursorInTheLine() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let grid = try await harness.grid()
        harness.type("echo above")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.lastOutput == "above" }
        harness.type("echo first second")
        try await harness.wait { harness.pane.shell.line == "echo first second" }
        try await harness.click(on: "second", grid: grid)
        harness.type("X")
        try await harness.wait { harness.pane.shell.line == "echo first Xsecond" }
        // Clicks on what is already printed leave the line alone.
        try harness.click(row: 0, column: 3, grid: grid, modifiers: [])
        harness.type("Y")
        try await harness.wait { harness.pane.shell.line == "echo first XYsecond" }
    }

    @Test func aClickWorksAtTheFirstPromptToo() async throws {
        let measured = try await PaneHarness()
        let grid = try await measured.grid()
        measured.close()
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("echo first second")
        try await harness.wait { harness.pane.shell.line == "echo first second" }
        try await harness.click(on: "second", grid: grid)
        harness.type("X")
        try await harness.wait { harness.pane.shell.line == "echo first Xsecond" }
        // Below the line, as when somebody clicks to focus the terminal, the cursor goes to the end.
        try harness.click(row: grid.rows - 2, column: 3, grid: grid, modifiers: [])
        harness.type("Y")
        try await harness.wait { harness.pane.shell.line.contains("Y") }
        #expect(harness.pane.shell.line == "echo first XsecondY")
    }

    @Test func theMenuOnALinkOpensAndCopiesIt() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let controller = MainWindowController(store: harness.store)
        harness.store.makeTerminalMenu = { controller.terminalMenu() }
        let view = try #require(harness.pane.session.view as? KeyedTerminalView)
        var opened: [String] = []
        harness.pane.session.onOpenFile = { opened.append($0) }
        // The address comes last, as a zsh can quote what is typed after one.
        harness.type("clear; echo /etc/hosts; echo /etc/missing; echo plain; echo https://example.com/page")
        harness.press(.return)
        try await harness.wait { harness.pane.session.text.contains("/page\n") && harness.finishedCommands > 0 }
        let lines = harness.pane.session.text.split(separator: "\n", omittingEmptySubsequences: false)
        let cell = try #require(harness.pane.session.cursorFrame).height

        func items(on line: Substring) throws -> [NSMenuItem] {
            let row = try #require(lines.firstIndex(of: line))
            let point = NSPoint(x: 30, y: view.bounds.height - 10 - (Double(row) + 0.5) * cell)
            let click = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: view.convert(point, to: nil), modifierFlags: .control, timestamp: 0,
                windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            return try #require(view.menu(for: click)).items
        }
        let web = try items(on: "https://example.com/page")
        #expect(web.prefix(3).map(\.title) == ["Open Link", "Copy Link", ""])
        #expect(web[1].representedObject as? String == "https://example.com/page")
        let file = try items(on: "/etc/hosts")
        #expect(file.prefix(3).map(\.title) == ["Open File", "Copy Path", ""])
        #expect(try items(on: "/etc/missing").first?.title == "Copy")
        #expect(try items(on: "plain").first?.title == "Copy")
        #expect(harness.pane.session.display.link == nil)

        controller.openLink(file[0])
        #expect(opened == ["/etc/hosts"])
    }

    @Test func theHintNamesTheLinkUnderThePointerWhileCommandIsHeld() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let view = harness.pane.session.view
        let display = harness.pane.session.display
        harness.type("clear; echo plain; echo https://example.com/page")
        harness.press(.return)
        try await harness.wait { harness.pane.session.text.contains("/page\n") && harness.finishedCommands > 0 }
        let lines = harness.pane.session.text.split(separator: "\n", omittingEmptySubsequences: false)
        let cell = try #require(harness.pane.session.cursorFrame).height

        func move(to line: Substring, _ modifiers: NSEvent.ModifierFlags) throws {
            let row = try #require(lines.firstIndex(of: line))
            let point = NSPoint(x: 30, y: view.bounds.height - 10 - (Double(row) + 0.5) * cell)
            view.mouseMoved(with: try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: view.convert(point, to: nil), modifierFlags: modifiers, timestamp: 0,
                windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            )))
        }
        func command(isHeld: Bool) throws {
            // With the bit of the left key, as the keyboard sends it.
            let flags = isHeld ? NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x8) : []
            view.flagsChanged(with: try #require(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55
            )))
        }
        try move(to: "https://example.com/page", .command)
        #expect(display.link == "https://example.com/page")
        try move(to: "plain", .command)
        #expect(display.link == nil)

        // The pointer rests on the link before the key goes down.
        try move(to: "https://example.com/page", [])
        #expect(display.link == nil)
        try command(isHeld: true)
        #expect(display.link == "https://example.com/page")
        try command(isHeld: false)
        #expect(display.link == nil)
    }

    @Test func aResetTakesBackWhatAProgramLeft() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let controller = MainWindowController(store: harness.store)
        let view = try #require(harness.pane.session.view as? KeyedTerminalView)
        harness.store.makeTerminalMenu = { NSMenu() }
        // The other set of characters, and the mouse for a program that is gone.
        harness.type("printf '\\e(0\\e[?1000h'")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && view.onMenu?() == nil }

        controller.resetTerminal(nil)
        try await harness.wait { view.onMenu?() != nil }
        harness.type("echo quite normal")
        try await harness.wait { harness.pane.session.text.contains("echo quite normal") }
        #expect(!harness.pane.session.text.contains("printf"))
    }

    @Test func aSelectionGoesToTheSearchAndToServices() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let view = try #require(harness.pane.session.view as? KeyedTerminalView)
        #expect(view.validRequestor(forSendType: .string, returnType: nil) == nil)
        // Typed any earlier, the text would be on the screen twice.
        try await harness.wait { harness.isEditingLine }
        harness.type("echo needle")
        try await harness.wait { harness.pane.session.text.contains("echo needle") }
        view.selectAll(nil)

        let pasteboard = NSPasteboard(name: .init("skein-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        #expect(view.validRequestor(forSendType: .string, returnType: nil) != nil)
        #expect(view.validRequestor(forSendType: .png, returnType: nil) == nil)
        #expect(view.writeSelection(to: pasteboard, types: [.string]))
        #expect(pasteboard.string(forType: .string)?.contains("echo needle") == true)

        pasteboard.clearContents()
        pasteboard.setString(" from a service", forType: .string)
        #expect(view.readSelection(from: pasteboard))
        try await harness.wait { harness.pane.session.text.contains("echo needle from a service") }

        let search = harness.pane.session.search
        search.use("needle\nsecond line")
        #expect(search.needle == "needle" && !search.isOpen)
        search.open()
        search.use("service")
        #expect(search.needle == "service" && search.isOpen)
        try await harness.wait { search.total == 1 }
        search.use("\n")
        #expect(search.needle == "service")
    }
}
