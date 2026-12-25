import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// Clicks and types in the real window, off screen, while a terminal has the keyboard.
@Suite(.serialized)
final class RenameTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-rename-\(UUID().uuidString)")
    private let suite = "terminal-rename-\(UUID().uuidString)"
    private let store: WorkspaceStore
    private let controller: MainWindowController
    private let window: NSWindow
    private let terminal: NSView

    init() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        store = WorkspaceStore(file: folder.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        controller = MainWindowController(store: store, defaults: try #require(UserDefaults(suiteName: suite)))
        window = try #require(controller.window)
        window.setFrameAutosaveName("")
        window.setFrame(NSRect(x: -4000, y: -4000, width: 1180, height: 760), display: false)
        store.open(store.active)
        terminal = try #require(store.active.focusedPane).session.view
        window.orderBack(nil)
        try await wait { self.terminal.window != nil }
        window.makeFirstResponder(terminal)
        try await Task.sleep(for: .milliseconds(300))
    }

    isolated deinit {
        window.orderOut(nil)
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// On the name of the first workspace.
    private var name: NSPoint { NSPoint(x: 60, y: window.contentLayoutRect.maxY - 20) }
    private var editor: NSTextView? { window.firstResponder as? NSTextView }

    private func wait(for condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    private func mouse(_ type: NSEvent.EventType, clicks: Int) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: name, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
        ))
    }

    private func click(times: Int) async throws {
        for count in 1 ... times {
            window.sendEvent(try mouse(.leftMouseDown, clicks: count))
            window.sendEvent(try mouse(.leftMouseUp, clicks: count))
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func press(_ key: String, code: UInt16) throws {
        window.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
            isARepeat: false, keyCode: code
        )))
    }

    @Test func theContextMenuOpensTheFieldWithTheNameSelected() async throws {
        var view = window.contentView?.hitTest(name)
        var menu: NSMenu?
        while let current = view, menu == nil {
            menu = current.menu(for: try mouse(.rightMouseDown, clicks: 1))
            view = current.superview
        }
        let found = try #require(menu)
        found.update()
        found.performActionForItem(at: found.indexOfItem(withTitle: "Rename"))
        try await wait { self.editor != nil }
        #expect(editor?.string == "Workspace 1")
        #expect(editor?.selectedRange() == NSRange(location: 0, length: 11))
    }

    @Test func aDoubleClickRenamesAndReturnGivesTheKeyboardBack() async throws {
        try await click(times: 2)
        try await wait { self.editor != nil }
        try #require(editor).insertText("Client work", replacementRange: NSRange(location: 0, length: 11))
        try press("\r", code: 36)
        try await wait { self.window.firstResponder === self.terminal }
        #expect(store.workspaces[0].name == "Client work")
        #expect(window.firstResponder === terminal)
    }

    @Test func escapeKeepsTheOldName() async throws {
        try await click(times: 2)
        try await wait { self.editor != nil }
        try #require(editor).insertText("Client work", replacementRange: NSRange(location: 0, length: 11))
        try press("\u{1B}", code: 53)
        try await wait { self.window.firstResponder === self.terminal }
        #expect(store.workspaces[0].name == "Workspace 1")
        #expect(window.firstResponder === terminal)
    }

    @Test func aClickElsewhereKeepsTheNewName() async throws {
        try await click(times: 2)
        try await wait { self.editor != nil }
        try #require(editor).insertText("Client work", replacementRange: NSRange(location: 0, length: 11))
        window.makeFirstResponder(terminal)
        try await wait { self.store.workspaces[0].name == "Client work" }
        #expect(store.workspaces[0].name == "Client work")
        #expect(window.firstResponder === terminal)
    }

    /// The folder of a workspace that the user named changes, and the field offers a new name.
    private func offerName() async throws {
        store.rename(store.workspaces[0], to: "Client work")
        await store.changeFolder(of: store.workspaces[0], to: folder.appending(path: "ticket-shop").path)
        try await wait { self.editor != nil }
        #expect(editor?.string == "Ticket Shop")
        #expect(store.workspaces[0].name == "Client work")
    }

    @Test func returnTakesTheNameForANewFolder() async throws {
        try await offerName()
        try press("\r", code: 36)
        try await wait { self.window.firstResponder === self.terminal }
        #expect(store.workspaces[0].name == "Ticket Shop")
        #expect(window.firstResponder === terminal)
    }

    @Test(arguments: [true, false])
    func escapeAndAClickElsewhereKeepTheUsersOwnName(byEscape: Bool) async throws {
        try await offerName()
        if byEscape { try press("\u{1B}", code: 53) } else { window.makeFirstResponder(terminal) }
        try await wait { self.store.workspaces[0].offeredName == nil }
        #expect(store.workspaces[0].offeredName == nil)
        #expect(store.workspaces[0].name == "Client work")
        #expect(window.firstResponder === terminal)
    }

    @Test func anEmptyNameGoesBackToTheOneOfTheFolder() async throws {
        await store.changeFolder(of: store.workspaces[0], to: folder.appending(path: "ticket-shop").path)
        store.rename(store.workspaces[0], to: "Client work")
        try await click(times: 2)
        try await wait { self.editor != nil }
        #expect((editor?.delegate as? NSTextField)?.placeholderString == "Ticket Shop")
        try #require(editor).insertText("", replacementRange: NSRange(location: 0, length: 11))
        try press("\r", code: 36)
        try await wait { self.store.workspaces[0].name == "Ticket Shop" }
        #expect(store.workspaces[0].name == "Ticket Shop")
    }

    @Test func aSingleClickDoesNotRename() async throws {
        try await click(times: 1)
        try await Task.sleep(for: .milliseconds(600))
        #expect(editor == nil)
        #expect(window.firstResponder === terminal)
    }

    @Test func theOutputOfANewTerminalLeavesTheKeyboardWhereItIs() async throws {
        store.addTab()
        let pane = try #require(store.active.focusedPane)
        let field = NSTextField(string: "")
        window.contentView?.addSubview(field)
        // Right after the terminal took the keyboard, before it reports anything.
        while window.firstResponder !== pane.session.view { await Task.yield() }
        window.makeFirstResponder(field)
        pane.session.display.scrolled(to: .init(total: 900, offset: 100, visible: 50))
        try await Task.sleep(for: .milliseconds(200))
        #expect(editor != nil)
    }

    @Test func theLastTitleButtonEndsWhereTheTerminalsEnd() throws {
        window.layoutIfNeeded()
        let buttons = try #require(window.titlebarAccessoryViewControllers.first?.view)
        let frame = buttons.convert(buttons.bounds, to: nil)
        let card = try #require(terminal.superview)
        #expect(frame.maxX == window.frame.width)
        #expect(frame.width == TitleButtons.width)
        #expect(card.convert(card.bounds, to: nil).maxX == frame.maxX - PaneAreaView.gap)
    }
}
