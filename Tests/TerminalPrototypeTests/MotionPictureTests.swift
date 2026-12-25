import AppKit
import Testing
@testable import TerminalPrototype

private nonisolated let motionPictures = ProcessInfo.processInfo.environment["MOTION_PICTURES"]

/// Takes pictures of the window while it changes, to look at the way between two states:
/// MOTION_PICTURES=<folder> scripts/test.sh --filter MotionPictureTests
/// The number in each name is the time since the change in milliseconds.
@Suite(.serialized, .enabled(if: motionPictures != nil))
struct MotionPictureTests {
    private let state = FileManager.default.temporaryDirectory.appending(path: "terminal-motion-\(UUID().uuidString)")
    private let suite = "terminal-motion-\(UUID().uuidString)"
    private let store: WorkspaceStore
    private let controller: MainWindowController
    private let window: NSWindow

    init() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        store = WorkspaceStore(file: state.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        controller = MainWindowController(store: store, defaults: try #require(UserDefaults(suiteName: suite)))
        window = try #require(controller.window)
        window.setFrameAutosaveName("")
        window.setFrame(NSRect(x: -4000, y: -4000, width: 900, height: 500), display: false)
        window.appearance = NSAppearance(named: .aqua)
        window.orderBack(nil)
    }

    private func close() {
        window.orderOut(nil)
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: state)
    }

    @Test func splits() async throws {
        defer { close() }
        try await film("first-terminal") { store.open(store.active) }
        try await run("clear; seq 1 40")
        try await film("split-right") { controller.splitRight(nil) }
        try await run("clear; print second")
        try await film("split-down") { controller.splitDown(nil) }
        guard case let .split(outer) = store.active.tree else { return #expect(Bool(false)) }
        store.active.resize(outer.id, to: 0.7)
        try await Task.sleep(for: .milliseconds(500))
        try await film("even-out") { controller.evenOutSplits(nil) }
        try await film("close-half") { controller.closePane(nil) }
        try await film("empty-workspace") { store.panes.forEach { store.active.remove($0.id) } }
    }

    @Test func tabsAndSidebar() async throws {
        defer { close() }
        store.open(store.active)
        try await run("clear; seq 1 40")
        try await film("new-tab") { controller.newTab(nil) }
        try await film("previous-tab") { controller.previousPane(nil) }
        controller.splitRight(nil)
        try await Task.sleep(for: .seconds(1))
        try await film("fold-sidebar") { controller.toggleSidebar(nil) }
        try await film("fold-workspace-in-rail") { store.active.isFolded = true }
        store.active.isFolded = false
        try await film("unfold-sidebar") { controller.toggleSidebar(nil) }
        try await film("find") { controller.find(nil) }
        try await film("close-find") { store.active.focusedPane?.session.search.close() }
    }

    @Test func rowsAndCards() async throws {
        defer { close() }
        store.open(store.active)
        store.addTab()
        try await Task.sleep(for: .seconds(1))
        try await film("fold-workspace") { store.active.isFolded = true }
        try await film("unfold-workspace") { store.active.isFolded = false }
        try await film("status") {
            store.panes[0].received(HookEvent(name: "PermissionRequest", sessionID: "s", toolName: "Bash"), isWatched: false)
        }
        try await film("offered-name") { store.active.offeredName = "Ticket Shop" }
        store.active.offeredName = nil
        try await Task.sleep(for: .milliseconds(300))
        try await film("symbol") { store.active.name = "Ticket Shop" }
        let rows = rows(in: try #require(window.contentView))
        try await film("card-opens", for: .milliseconds(900)) { rows[1].entered?(rows[1]) }
        try await Task.sleep(for: .seconds(2))
        try await film("card-moves") {
            rows[1].left?()
            rows[3].entered?(rows[3])
        }
        try await film("card-closes", for: .milliseconds(500)) { rows[3].left?() }
    }

    private func rows(in view: NSView) -> [PointerView] {
        let found = view.subviews.flatMap(rows) + [view].compactMap { $0 as? PointerView }
        return found.sorted { $0.convert(NSPoint.zero, to: nil).y > $1.convert(NSPoint.zero, to: nil).y }
    }

    private func run(_ command: String) async throws {
        try await Task.sleep(for: .seconds(1))
        let session = try #require(store.active.focusedPane).session
        session.paste(command)
        session.view.keyDown(with: try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        )))
        try await Task.sleep(for: .milliseconds(500))
    }

    private func film(_ name: String, for length: Duration = .milliseconds(400), _ change: () -> Void) async throws {
        var pictures = [(time: Duration.zero, image: try picture())]
        let start = ContinuousClock.now
        change()
        while ContinuousClock.now - start < length {
            try await Task.sleep(for: .milliseconds(12))
            pictures.append((ContinuousClock.now - start, try picture()))
        }
        let folder = URL(filePath: try #require(motionPictures))
        for (time, image) in pictures {
            let milliseconds = String(format: "%03d", Int(time / .milliseconds(1)))
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: folder.appending(path: "\(name)-\(milliseconds).png"))
        }
        try await Task.sleep(for: .milliseconds(300))
    }

    /// What the window server shows of the window and its cards. Views only know the state at the end of an animation,
    /// and a program may take pictures of its own windows without a permission. The SDK hides the function, the
    /// system still has it.
    private func picture() throws -> CGImage {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"))
        let capture = unsafeBitCast(symbol, to: Capture.self)
        var numbers = ((window.childWindows ?? []).reversed() + [window]).map { UnsafeRawPointer(bitPattern: $0.windowNumber) }
        let windows = try #require(CFArrayCreate(nil, &numbers, numbers.count, nil))
        let top = try #require(NSScreen.screens.first).frame.maxY - window.frame.maxY
        let area = CGRect(origin: CGPoint(x: window.frame.minX, y: top), size: window.frame.size)
        return try #require(capture(area, windows, CGWindowImageOption.nominalResolution.rawValue)).takeRetainedValue()
    }
}
