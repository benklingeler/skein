import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// No shell runs here: the sessions never enter a window. No test opens the menu of the row, because an open menu
/// takes the mouse and the keyboard of the whole Mac.
@Suite(.serialized)
final class NewWorkspaceTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-new-\(UUID().uuidString)")
    private let store: WorkspaceStore

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        store = WorkspaceStore(file: folder.appending(path: "workspaces.json").withTwoWorkspaces) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        store.open(store.active)
    }

    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func aBlankWorkspaceStartsInTheHomeFolder() throws {
        store.active.focusedPane?.directoryChanged(to: "/usr/share")
        store.addBlankWorkspace()
        let new = try #require(store.workspaces.last)
        #expect(store.workspaces.count == 3)
        #expect(store.active === new)
        #expect(new.folder == FileManager.default.homeDirectoryForCurrentUser.path)
        #expect(new.name == "Home")
        #expect(new.panes.map(\.directory) == [new.folder])
    }

    @Test func aLongListScrollsToTheNewWorkspace() async throws {
        for _ in 0 ..< 12 { store.addWorkspace(folder: "/usr/share") }
        store.open(store.workspaces[0])
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 232, height: 400), styleMask: [.borderless],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: SidebarView(store: store) {})
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(300))
        let list = try #require(scrollView(in: window.contentView))
        #expect(list.documentVisibleRect.minY == 0)
        store.addBlankWorkspace()
        try await wait { list.documentVisibleRect.minY > 0 }
    }

    private func scrollView(in view: NSView?) -> NSScrollView? {
        (view as? NSScrollView) ?? view?.subviews.lazy.compactMap(scrollView).first
    }
}
