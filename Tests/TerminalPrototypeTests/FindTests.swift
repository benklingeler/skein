import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// Searches a real terminal, and types into the bar in the real window, off screen.
/// WINDOW_PICTURES=<folder> also draws the bar.
@Suite(.serialized)
struct FindTests {
    @Test func theEngineFindsMatchesAndGoesThroughThem() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("clear; for i in 1 2 3; do print -r -- \"needle: a\\\\b $i\"; done")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        let search = harness.pane.session.search

        search.open()
        search.change(to: "needle: a\\b")
        try await harness.wait { search.total == 3 }
        #expect(search.summary == "3 found")
        search.next()
        try await harness.wait { search.selected != nil }
        #expect(search.summary == "1 of 3")
        search.next()
        try await harness.wait { search.selected == 1 }
        search.previous()
        try await harness.wait { search.selected == 0 }

        search.change(to: "nothing like this")
        try await harness.wait { search.summary == "Not found" }
        search.close()
        #expect(search.summary == nil)
        #expect(search.needle == "nothing like this")
    }

    @Test func nextOpensTheBarAgainWithTheLastText() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        harness.type("clear; print one more word")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        let search = harness.pane.session.search
        search.open()
        search.change(to: "more word")
        search.close()
        search.next()
        #expect(search.isOpen)
        try await harness.wait { search.selected == 0 }
    }

    @Test(arguments: ["light", "dark"])
    func theBarTakesTheKeyboardAndGivesItBack(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-find-\(UUID().uuidString)")
        let suite = "terminal-find-\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = WorkspaceStore(file: folder.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        let controller = MainWindowController(store: store, defaults: try #require(UserDefaults(suiteName: suite)))
        let window = try #require(controller.window)
        window.setFrameAutosaveName("")
        window.setFrame(NSRect(x: -4000, y: -4000, width: 900, height: 500), display: false)
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        store.open(store.active)
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let session = try #require(store.active.focusedPane).session
        try await wait { session.view.window != nil }
        window.makeFirstResponder(session.view)
        try await Task.sleep(for: .milliseconds(500))

        controller.find(nil)
        try await wait { window.firstResponder is NSTextView }
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("zz", replacementRange: NSRange(location: 0, length: 0))
        #expect(session.search.needle == "zz")
        try await wait { session.search.summary == "Not found" }
        #expect(session.search.summary == "Not found")
        try draw(window, "find-\(theme)")

        window.makeFirstResponder(session.view)
        controller.find(nil)
        try await wait { window.firstResponder is NSTextView }
        #expect((window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: 2))

        window.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false, keyCode: 53
        )))
        try await wait { window.firstResponder === session.view }
        #expect(!session.search.isOpen)
        #expect(window.firstResponder === session.view)
    }

    private func wait(for condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    private func draw(_ window: NSWindow, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["WINDOW_PICTURES"] else { return }
        let view = try #require(window.contentView?.superview)
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?
            .write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}
