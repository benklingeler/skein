import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// Clicks on New Workspace in a sidebar off screen. No shell runs here: the sessions never enter a window.
@Suite(.serialized)
final class NewWorkspaceTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-new-\(UUID().uuidString)")
    private let store: WorkspaceStore
    private let window = NSWindow(
        contentRect: NSRect(x: -4000, y: -4000, width: 232, height: 400), styleMask: [.borderless],
        backing: .buffered, defer: false
    )
    private var folderQuestions = 0

    init() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        store = WorkspaceStore(file: folder.appending(path: "workspaces.json").withTwoWorkspaces) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        store.open(store.active)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: SidebarView(store: store) { [weak self] in self?.folderQuestions += 1 }
        )
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(300))
    }

    isolated deinit {
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Clicks the row at the bottom and chooses from the menu that opens. Returns the titles in it.
    private func choose(_ title: String) async throws -> [String] {
        var titles: [String] = []
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
        ) { notification in
            nonisolated(unsafe) let menu = notification.object as? NSMenu
            MainActor.assumeIsolated {
                guard let menu else { return }
                titles = menu.items.map(\.title)
                menu.cancelTrackingWithoutAnimation()
                menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 80, y: 14), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            )))
        }
        try await wait { !titles.isEmpty }
        return titles
    }

    @Test func startBlankOpensAWorkspaceInTheHomeFolder() async throws {
        store.active.focusedPane?.directoryChanged(to: "/usr/share")
        #expect(try await choose("Start Blank") == ["Choose Folder…", "Start Blank"])
        try await wait { self.store.workspaces.count == 3 }
        let new = try #require(store.workspaces.last)
        #expect(store.active === new)
        #expect(new.folder == FileManager.default.homeDirectoryForCurrentUser.path)
        #expect(new.name == "Home")
        #expect(new.panes.map(\.directory) == [new.folder])
        #expect(folderQuestions == 0)
    }

    @Test func chooseFolderAsksForOne() async throws {
        _ = try await choose("Choose Folder…")
        try await wait { self.folderQuestions == 1 }
        #expect(folderQuestions == 1)
        #expect(store.workspaces.count == 2)
    }

    /// The row keeps its place below a list that is longer than the window, and the new workspace comes into view.
    @Test func aLongListScrollsToTheNewWorkspace() async throws {
        for _ in 0 ..< 12 { store.addWorkspace(folder: "/usr/share") }
        store.open(store.workspaces[0])
        try await Task.sleep(for: .milliseconds(300))
        let list = try #require(scrollView(in: window.contentView))
        list.contentView.scroll(to: .zero)
        _ = try await choose("Start Blank")
        try await wait { list.documentVisibleRect.minY > 0 }
        #expect(store.workspaces.count == 15)
        #expect(list.documentVisibleRect.minY > 0)
    }

    private func scrollView(in view: NSView?) -> NSScrollView? {
        (view as? NSScrollView) ?? view?.subviews.lazy.compactMap(scrollView).first
    }
}
