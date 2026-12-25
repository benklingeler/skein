import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

@Suite(.serialized)
struct HoverCardTests {
    private final class Probe {
        var isRunning = false
    }

    private struct Card: View {
        let probe: Probe

        var body: some View {
            Text("Card").frame(width: 200, height: 80).task {
                probe.isRunning = true
                try? await Task.sleep(for: .seconds(60))
                probe.isRunning = false
            }
        }
    }

    private func makeWindow() -> (NSWindow, NSView) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 400, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let row = NSView(frame: NSRect(x: 8, y: 200, width: 200, height: 40))
        window.contentView?.addSubview(row)
        window.orderBack(nil)
        return (window, row)
    }

    private func wait(for condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func aCardOpensAfterAMomentAndClosesWithItsReadings() async throws {
        let (window, row) = makeWindow()
        defer { window.close() }
        let hoverCard = HoverCard()
        let probe = Probe()
        hoverCard.pointerEntered(row) { AnyView(Card(probe: probe)) }
        #expect(hoverCard.panel == nil)
        try await wait { hoverCard.panel != nil && probe.isRunning }
        let panel = try #require(hoverCard.panel)
        #expect(!panel.canBecomeKey)
        #expect(panel.frame.size == CGSize(width: 200, height: 80))
        #expect(probe.isRunning)

        hoverCard.pointerLeft()
        try await wait { hoverCard.panel == nil && !probe.isRunning }
        #expect(hoverCard.panel == nil)
        #expect(!probe.isRunning)
    }

    @Test func aCardOpensInItsPlaceAndMovesAlongToTheNextRow() async throws {
        let (window, row) = makeWindow()
        defer { window.close() }
        let other = NSView(frame: NSRect(x: 8, y: 100, width: 200, height: 40))
        window.contentView?.addSubview(other)
        func place(beside row: NSView) -> CGRect {
            let anchor = window.convertToScreen(row.convert(row.bounds, to: nil))
            return CGRect(x: anchor.maxX + 8, y: anchor.maxY - 80, width: 200, height: 80)
        }
        let hoverCard = HoverCard()
        hoverCard.pointerEntered(row) { AnyView(Card(probe: Probe())) }
        try await wait { hoverCard.panel != nil }
        let panel = try #require(hoverCard.panel)
        #expect(panel.frame == place(beside: row))

        hoverCard.pointerLeft()
        hoverCard.pointerEntered(other) { AnyView(Card(probe: Probe())) }
        try await wait { panel.frame == place(beside: other) }
        #expect(panel.frame == place(beside: other))
        #expect(hoverCard.panel === panel)
        hoverCard.hide()
    }

    @Test(arguments: ["light", "dark"])
    func everySidebarRowOpensItsCardBesideIt(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let file = FileManager.default.temporaryDirectory.appending(path: "terminal-card-\(UUID().uuidString)/w.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = WorkspaceStore(file: file) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        store.addTab()
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 232, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        let sidebar = NSHostingView(rootView: SidebarView(store: store))
        window.contentView = sidebar
        window.orderBack(nil)
        defer { window.close() }
        try await wait { rows(in: sidebar).count == 3 }

        let rows = rows(in: sidebar)
        #expect(rows.count == 3)
        for row in rows {
            row.mouseEntered(with: try #require(NSEvent.enterExitEvent(
                with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
            )))
            let anchor = window.convertToScreen(row.convert(row.bounds, to: nil))
            func card() -> NSWindow? { window.childWindows?.first { $0.frame.maxY == anchor.maxY } }
            try await wait { card() != nil }
            #expect(card()?.frame.minX == anchor.maxX + 8)
            #expect(card()?.frame.width == 300)
        }
        if let folder = ProcessInfo.processInfo.environment["WINDOW_PICTURES"] {
            try await Task.sleep(for: .milliseconds(500))
            let view = try #require(window.childWindows?.first?.contentView)
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?
                .write(to: URL(filePath: folder).appending(path: "hover-\(theme).png"))
        }
    }

    private func rows(in view: NSView) -> [PointerView] {
        let found = view.subviews.flatMap(rows) + [view].compactMap { $0 as? PointerView }
        return found.sorted { $0.convert(NSPoint.zero, to: nil).y > $1.convert(NSPoint.zero, to: nil).y }
    }

    @Test func passingOverARowOpensNothingAndTheCardStaysUnderThePointer() async throws {
        let (window, row) = makeWindow()
        defer { window.close() }
        let hoverCard = HoverCard()
        let probe = Probe()
        hoverCard.pointerEntered(row) { AnyView(Card(probe: probe)) }
        hoverCard.pointerLeft()
        try await Task.sleep(for: .milliseconds(800))
        #expect(hoverCard.panel == nil)

        hoverCard.pointerEntered(row) { AnyView(Card(probe: probe)) }
        try await wait { hoverCard.panel != nil }
        hoverCard.pointerLeft()
        hoverCard.pointerEntered(row) { AnyView(Card(probe: probe)) }
        try await Task.sleep(for: .milliseconds(500))
        #expect(hoverCard.panel != nil)
        hoverCard.hide()
    }
}
