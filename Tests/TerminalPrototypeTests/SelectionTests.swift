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
