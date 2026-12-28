import AppKit
import Testing
@testable import TerminalPrototype

/// Closing asks only while something runs. No shell runs here: the busy agent is one that said so.
@Suite(.serialized)
final class CloseTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-close-\(UUID().uuidString)")
    private let store: WorkspaceStore
    private let window = NSWindow(
        contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: false
    )

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        store = WorkspaceStore(file: folder.appending(path: "workspaces.json").withTwoWorkspaces) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        store.open(store.workspaces[0])
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
    }

    isolated deinit {
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Presses a button of the question, from the right.
    private func press(_ index: Int) async throws {
        let sheet = try #require(window.attachedSheet)
        func buttons(in view: NSView) -> [NSButton] {
            view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) }
        }
        let titled = buttons(in: try #require(sheet.contentView)).filter { ["Close", "Cancel"].contains($0.title) }
        try #require(titled.first { $0.title == ["Close", "Cancel"][index] }).performClick(nil)
        try await wait { self.window.attachedSheet == nil }
    }

    @Test func anIdleWorkspaceClosesAtOnceAndComesBack() {
        let workspace = store.workspaces[0]
        store.close(workspace, askingIn: window)
        #expect(window.attachedSheet == nil)
        #expect(store.workspaces.map(\.name) == ["Workspace 2"])
        store.reopen()
        #expect(store.workspaces.map(\.name) == ["Workspace 1", "Workspace 2"])
    }

    @Test func aBusyWorkspaceAsksFirst() async throws {
        let workspace = store.workspaces[0]
        workspace.panes[0].received(HookEvent(name: "UserPromptSubmit", sessionID: "s"), isWatched: false)
        store.close(workspace, askingIn: window)
        #expect(store.workspaces.count == 2)
        try await press(1)
        #expect(store.workspaces.count == 2)
        store.close(workspace, askingIn: window)
        try await press(0)
        #expect(store.workspaces.map(\.name) == ["Workspace 2"])
    }

    @Test func theKeyForATerminalAlsoClosesAnEmptyWorkspaceButNotTheLast() {
        let controller = MainWindowController(store: store)
        let item = NSMenuItem(
            title: "Close Terminal", action: #selector(MainWindowController.closePane), keyEquivalent: "w"
        )
        #expect(controller.validateMenuItem(item) && item.title == "Close Terminal")
        controller.closePane(nil)
        #expect(store.workspaces.count == 2 && store.active.panes.isEmpty)
        #expect(controller.validateMenuItem(item) && item.title == "Close Empty Workspace")
        controller.closePane(nil)
        #expect(store.workspaces.map(\.name) == ["Workspace 2"])
        #expect(store.active.panes.count == 1, "The next one opens")
        controller.closePane(nil)
        #expect(store.active.panes.isEmpty && !controller.validateMenuItem(item))
        controller.closePane(nil)
        #expect(store.workspaces.count == 1)
    }
}
