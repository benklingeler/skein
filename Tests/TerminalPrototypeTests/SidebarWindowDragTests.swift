import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// Drags in the sidebar of a window that counts how often it is asked to move.
@Suite(.serialized)
final class SidebarWindowDragTests {
    private final class CountingWindow: NSWindow {
        var moves = 0
        override func performDrag(with _: NSEvent) { moves += 1 }
    }

    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-drag-\(UUID().uuidString)")
    private let store: WorkspaceStore
    private let window: CountingWindow
    private var newWorkspaces = 0

    init() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        store = WorkspaceStore(file: folder.appending(path: "workspaces.json").withTwoWorkspaces) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        window = CountingWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 232, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SidebarView(store: store) { [weak self] in self?.newWorkspaces += 1 })
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(300))
    }

    isolated deinit {
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Counted from the upper left corner of the sidebar.
    private func drag(fromX x: CGFloat, y: CGFloat) async throws {
        let start = NSPoint(x: x, y: 600 - y)
        try send(.leftMouseDown, at: start)
        for step in 1 ... 5 {
            try send(.leftMouseDragged, at: NSPoint(x: start.x, y: start.y - Double(step) * 5))
            try await Task.sleep(for: .milliseconds(20))
        }
        try send(.leftMouseUp, at: NSPoint(x: start.x, y: start.y - 25))
        try await Task.sleep(for: .milliseconds(50))
    }

    private func send(_ type: NSEvent.EventType, at place: NSPoint) throws {
        window.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )))
    }

    @Test(arguments: [232.0, 60.0])
    func anEmptyPlaceMovesTheWindow(width: CGFloat) async throws {
        window.setContentSize(NSSize(width: width, height: 600))
        try await Task.sleep(for: .milliseconds(200))
        try await drag(fromX: 30, y: 500)
        #expect(window.moves == 1)
        #expect(newWorkspaces == 0)
    }

    @Test func aWorkspaceIsDraggedWithoutTheWindow() async throws {
        try await drag(fromX: 60, y: 20)
        #expect(window.moves == 0)
        #expect(!store.workspaces[0].isFolded)
    }

    @Test func aWindowInTheBackgroundMovesWithTheFirstClick() throws {
        let place = NSPoint(x: 30, y: 100)
        let view = try #require(window.contentView?.hitTest(place))
        #expect(view.acceptsFirstMouse(for: nil))
    }
}
