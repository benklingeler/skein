import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// Clicks on workspaces in a sidebar off screen. No shell runs here: the sessions never enter a window.
/// WINDOW_PICTURES=<folder> also draws the folded states.
@Suite(.serialized)
final class WorkspaceFoldTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-fold-\(UUID().uuidString)")
    private var file: URL { folder.appending(path: "workspaces.json") }
    private let store: WorkspaceStore
    private var windows: [NSWindow] = []

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        store = Self.makeStore(folder.appending(path: "workspaces.json"))
        store.workspaces[0].folder = "/usr/share"
        store.open(store.active)
    }

    isolated deinit {
        windows.forEach { $0.close() }
        try? FileManager.default.removeItem(at: folder)
    }

    private static func makeStore(_ file: URL) -> WorkspaceStore {
        WorkspaceStore(file: file.withTwoWorkspaces) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
    }

    private func showSidebar(width: CGFloat = 232, theme: String = "light") async throws -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: width, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        windows.append(window)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: SidebarView(store: store) {}.background(Color.brandFrame))
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(300))
        return window
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    private func click(_ point: NSPoint, in window: NSWindow) async throws {
        window.sendEvent(try event(.leftMouseDown, at: point, in: window))
        window.sendEvent(try event(.leftMouseUp, at: point, in: window))
        try await Task.sleep(for: .milliseconds(50))
    }

    /// On the name of the first workspace.
    private let name = NSPoint(x: 80, y: 376)
    /// On its icon, which is an arrow under a real pointer.
    private let icon = NSPoint(x: 24, y: 376)

    @Test func aClickOnTheOpenWorkspaceFoldsAndUnfoldsIt() async throws {
        let window = try await showSidebar()
        try await click(name, in: window)
        #expect(store.workspaces[0].isFolded)
        #expect(store.active === store.workspaces[0])
        // At once, as every click counts.
        try await click(name, in: window)
        #expect(!store.workspaces[0].isFolded)
        #expect(store.panes.count == 1)
    }

    @Test func theArrowFoldsAWorkspaceWithoutOpeningIt() async throws {
        store.open(store.workspaces[1])
        let window = try await showSidebar()
        try await click(icon, in: window)
        #expect(store.workspaces[0].isFolded)
        try await click(icon, in: window)
        #expect(!store.workspaces[0].isFolded)
        #expect(store.active === store.workspaces[1])
        try await click(name, in: window)
        #expect(store.active === store.workspaces[0])
        #expect(!store.workspaces[0].isFolded)
    }

    @Test func theIconOfAnEmptyWorkspaceOpensIt() async throws {
        store.workspaces[0].remove(store.workspaces[0].panes[0].id)
        store.open(store.workspaces[1])
        let window = try await showSidebar()
        try await click(icon, in: window)
        #expect(store.active === store.workspaces[0])
        #expect(store.workspaces[0].panes.count == 1)
        #expect(!store.workspaces[0].isFolded)
    }

    /// What the plus does. It shows only under a real pointer, which a window off screen never gets.
    @Test func aNewTerminalStartsInTheFolderOfItsWorkspace() {
        let first = store.workspaces[0]
        first.isFolded = true
        first.panes[0].directoryChanged(to: "/usr/lib")
        store.open(store.workspaces[1])
        store.addTab(to: first)
        #expect(first.panes.count == 2)
        #expect(first.focusedPane?.directory == "/usr/share")
        #expect(store.active === first)
        #expect(!first.isFolded)
    }

    @Test func aNewTabOrSplitShowsInAFoldedWorkspace() {
        for add in [{ self.store.addTab() }, { self.store.split(.stacked) }] {
            store.active.isFolded = true
            add()
            #expect(!store.active.isFolded)
        }
    }

    @Test func aFoldedWorkspaceOpensWithItsTerminals() {
        store.workspaces[0].isFolded = true
        store.open(store.workspaces[1])
        #expect(store.workspaces[0].isFolded)
        store.openOrFold(store.workspaces[0])
        #expect(store.active === store.workspaces[0])
        #expect(!store.workspaces[0].isFolded)
    }

    @Test func anEmptyWorkspaceStartsATerminalInsteadOfFolding() {
        store.openOrFold(store.workspaces[1])
        store.workspaces[1].remove(store.workspaces[1].panes[0].id)
        store.openOrFold(store.workspaces[1])
        #expect(store.workspaces[1].panes.count == 1)
        #expect(!store.workspaces[1].isFolded)
    }

    @Test func aRestartKeepsTheFoldAndReadsFilesFromBefore() throws {
        store.openOrFold(store.active)
        store.saveForQuit()
        #expect(Self.makeStore(file).workspaces.map(\.isFolded) == [true, false])

        let saved = try String(contentsOf: file, encoding: .utf8)
        let before = saved.replacing("\"isFolded\":true,", with: "").replacing("\"isFolded\":false,", with: "")
        #expect(!before.contains("isFolded"))
        try before.write(to: file, atomically: true, encoding: .utf8)
        let restarted = Self.makeStore(file)
        #expect(restarted.damage == nil)
        #expect(restarted.workspaces.map(\.isFolded) == [false, false])
        #expect(restarted.panes.count == 1)
    }

    @Test func aFoldedWorkspaceSaysFirstWhatNeedsTheUser() {
        let workspace = store.workspaces[0]
        for _ in 0 ..< 3 { store.addTab() }
        #expect(workspace.news == nil)
        receive(.userPromptSubmit, in: workspace.panes[0])
        #expect(workspace.news == nil)
        receive(.stop, in: workspace.panes[1])
        #expect(workspace.news == "1 finished")
        receive(.permissionRequest, tool: "Bash", in: workspace.panes[2])
        #expect(workspace.news == "1 needs you")
        receive(.stopFailure, in: workspace.panes[3])
        #expect(workspace.news == "2 need you")
    }

    private func receive(_ name: HookEvent.Name, tool: String? = nil, in pane: Pane) {
        pane.received(HookEvent(name: name.rawValue, sessionID: "s", toolName: tool), isWatched: false)
    }

    private nonisolated static let pictures = ProcessInfo.processInfo.environment["WINDOW_PICTURES"]

    private func savePicture(of window: NSWindow, _ name: String) throws {
        let view = try #require(window.contentView)
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?
            .write(to: URL(filePath: try #require(Self.pictures)).appending(path: "\(name).png"))
    }

    /// A project icon, symbols, letters and the field that offers a name.
    @Test(.enabled(if: pictures != nil), arguments: ["light", "dark"])
    func everyKindOfIconIsDrawn(theme: String) async throws {
        let icon = folder.appending(path: "acme-flow/favicon.svg")
        try FileManager.default.createDirectory(at: icon.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="#2255CC"/></svg>"##.utf8).write(to: icon)
        for name in ["acme-flow", "ticket-shop", "weather-lab", "notes-mcp", "home-infra", "paper-companies", "acme"] {
            store.addWorkspace(folder: folder.appending(path: name).path)
            await store.active.iconSearch?.value
        }
        store.rename(store.workspaces[1], to: "Client work")
        for (width, kind) in [(232.0, "list"), (60, "rail")] {
            let window = try await showSidebar(width: width, theme: theme)
            window.setContentSize(NSSize(width: width, height: 780))
            try await Task.sleep(for: .milliseconds(300))
            try savePicture(of: window, "icons-\(kind)-\(theme)")
        }
        await store.changeFolder(of: store.workspaces[1], to: folder.appending(path: "music-school").path)
        let window = try await showSidebar(theme: theme)
        try await Task.sleep(for: .milliseconds(500))
        try savePicture(of: window, "icons-offer-\(theme)")
    }

    @Test(.enabled(if: pictures != nil), arguments: ["light", "dark"])
    func everyFoldedStateIsDrawn(theme: String) async throws {
        let names = ["Client work", "A workspace with a name that is far too long", "Website", "Notes", "Empty"]
        for name in names.dropFirst(2) { store.addWorkspace(folder: "/usr/share", name: name) }
        for (workspace, name) in zip(store.workspaces, names) { store.rename(workspace, to: name) }
        store.workspaces[4].remove(store.workspaces[4].panes[0].id)
        for workspace in store.workspaces.prefix(4) {
            store.open(workspace)
            for _ in 0 ..< 2 { store.addTab() }
        }
        receive(.permissionRequest, tool: "Bash", in: store.workspaces[0].panes[0])
        for _ in 0 ..< 9 { store.addTab(to: store.workspaces[1]) }
        receive(.stop, in: store.workspaces[2].panes[0])
        for workspace in store.workspaces.prefix(3) { workspace.isFolded = true }

        for (width, kind) in [(232.0, "list"), (60, "rail")] {
            for (index, state) in ["open", "other"].enumerated() {
                store.open(store.workspaces[index == 0 ? 0 : 3])
                let window = try await showSidebar(width: width, theme: theme)
                try savePicture(of: window, "fold-\(kind)-\(state)-\(theme)")
            }
        }
    }
}
