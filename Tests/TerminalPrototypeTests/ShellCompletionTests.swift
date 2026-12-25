import AppKit
import Foundation
import SwiftUI
import Testing
@testable import TerminalPrototype

/// The whole way: keys into a real zsh, its completions into the menu and the chosen one back into the line.
@Suite(.serialized)
struct ShellCompletionTests {
    /// The harness starts in its own temporary folder and removes that one when it closes, wherever the shell is then.
    private func start(_ services: ShellServices = ShellServices()) async throws -> PaneHarness {
        let harness = try await PaneHarness(services: services)
        for path in ["fruit/apples/red ones", "fruit/apples/green", "fruit/pears"] {
            try FileManager.default.createDirectory(
                at: harness.folder.appending(path: path), withIntermediateDirectories: true
            )
        }
        try Data().write(to: harness.folder.appending(path: "fruit/apples/it's.txt"))
        harness.type("cd fruit")
        harness.press(.return)
        try await harness.wait { harness.pane.directory.hasSuffix("/fruit") && harness.pane.shell.isAtPrompt }
        return harness
    }

    private func labels(_ harness: PaneHarness) -> [String] { harness.pane.shell.menu.completions.map(\.label) }

    @Test func foldersAreOfferedWhileTypingAndTabTakesThem() async throws {
        let harness = try await start()
        defer { harness.close() }
        harness.type("cd ")
        try await harness.wait { labels(harness) == ["apples", "pears"] }
        harness.type("ap")
        try await harness.wait { labels(harness) == ["apples"] }
        harness.press(.tab)
        try await harness.wait { Set(labels(harness)) == ["green", "red ones"] }
        harness.press(.down)
        harness.press(.down)
        #expect(harness.pane.shell.menu.selected == 1)
        harness.press(.return)
        try await harness.wait { harness.pane.session.text.contains(#"cd apples/red\ ones/"#) }
        harness.press(.return)
        try await harness.wait { harness.pane.directory.hasSuffix("apples/red ones") }
    }

    @Test func returnRunsTheLineWhileTheMenuIsOpen() async throws {
        let harness = try await start()
        defer { harness.close() }
        harness.type("ls ")
        try await harness.wait { harness.pane.shell.menu.isOpen }
        harness.press(.return)
        try await harness.wait {
            harness.pane.shell.last?.record.command.trimmingCharacters(in: .whitespaces) == "ls"
        }
        #expect(harness.pane.shell.last?.record.exitCode == 0)
        #expect(!harness.pane.shell.menu.isOpen)
    }

    @Test func commandsAreRecordedWithTheirResult() async throws {
        let harness = try await start()
        defer { harness.close() }
        harness.type("sleep 0.3; false")
        harness.press(.return)
        try await harness.wait {
            harness.pane.shell.last?.record.command == "sleep 0.3; false" && harness.pane.shell.isAtPrompt
        }
        #expect(harness.pane.shell.running == nil)
        let record = try #require(harness.pane.shell.last?.record)
        #expect(record.exitCode == 1)
        #expect(try #require(record.seconds) >= 0.3)
        #expect(record.directory == harness.pane.directory)
        #expect(harness.store.services.history.records.map(\.command) == ["cd fruit", "sleep 0.3; false"])
    }

    @Test func aTurnedOffMenuLeavesTabToTheShell() async throws {
        let settings = AppSettings()
        settings.completesOnTab = false
        settings.completesWhileTyping = false
        let harness = try await start(ShellServices(settings: settings))
        defer { harness.close() }
        harness.type("cd pe")
        try await Task.sleep(for: .milliseconds(500))
        #expect(!harness.pane.shell.menu.isOpen)
        harness.press(.tab)
        try await harness.wait { harness.pane.session.text.contains("cd pears/") }
    }

    /// Without the menu while typing, Tab in the shell itself has to open it.
    @Test func tabOpensTheMenu() async throws {
        let settings = AppSettings()
        settings.completesWhileTyping = false
        let harness = try await start(ShellServices(settings: settings))
        defer { harness.close() }
        harness.type("cd ")
        try await harness.wait { harness.pane.shell.line == "cd " }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!harness.pane.shell.menu.isOpen)
        harness.press(.tab)
        try await harness.wait { labels(harness) == ["apples", "pears"] }
        #expect(harness.pane.shell.menu.selected == 0)
    }

    /// Its rows change with every key, so none may stay behind from the entries before.
    @Test func theMenuShowsOnlyTheNewEntries() async throws {
        func list(_ labels: [String], before: Int) -> CompletionList {
            CompletionList(completions: labels.map {
                Completion(text: $0, label: $0, note: "", kind: .folder, end: "/", before: before, after: 0)
            }, selected: nil, width: 220) { _ in }
        }
        func picture(of view: NSView) async throws -> Data {
            try await Task.sleep(for: .milliseconds(200))
            view.layoutSubtreeIfNeeded()
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            return try #require(picture.tiffRepresentation)
        }
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func show(_ list: CompletionList) -> NSHostingView<CompletionList> {
            let view = NSHostingView(rootView: list)
            window.contentView = view
            window.setContentSize(NSSize(width: 220, height: 100))
            window.orderBack(nil)
            return view
        }

        let new = list(["SkeinLink", "TerminalPrototype", "sk"], before: 0)
        let expected = try await picture(of: show(new))
        let view = show(list(["Sources"], before: 3))
        let old = try await picture(of: view)
        view.rootView = new
        let changed = try await picture(of: view)
        #expect(old != expected)
        #expect(changed == expected)
    }

    @Test func theMenuStandsUnderTheWord() async throws {
        let harness = try await start()
        defer { harness.close() }
        let popup = CompletionPopup(session: harness.pane.session, shell: harness.pane.shell)
        harness.type("cd ")
        try await harness.wait { popup.panel != nil }
        let panel = try #require(popup.panel)
        let window = try #require(harness.pane.session.view.window)
        let cursor = try #require(harness.pane.session.cursorFrame)
        #expect(cursor.width > 5 && cursor.width < 12 && cursor.height > 12 && cursor.height < 24)
        #expect(panel.parent === window)
        #expect(panel.frame.height == 2 * CompletionList.rowHeight + 10)
        harness.press(.escape)
        try await harness.wait { popup.panel == nil }
    }
}
