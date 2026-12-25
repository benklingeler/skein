import AppKit
import SwiftUI

/// Shows a card beside the row under the pointer. The card never takes the keyboard from the terminal and stays
/// open while the pointer is on it, so its buttons can be reached.
final class HoverCard {
    private static let delay = Duration.milliseconds(500)
    private static let grace = Duration.milliseconds(250)
    private static let distance: CGFloat = 8

    private(set) var panel: NSPanel?
    private weak var row: NSView?
    private var next: Task<Void, Never>?
    private var clicks: Any?

    func pointerEntered(_ row: NSView, card: @escaping () -> AnyView) {
        if panel != nil, self.row === row {
            next?.cancel()
            return
        }
        after(panel == nil ? Self.delay : .milliseconds(80)) { [weak self, weak row] in
            if let row, row.window != nil { self?.show(card(), beside: row) }
        }
    }

    func pointerLeft() {
        after(Self.grace) { [weak self] in self?.hide() }
    }

    func hide() {
        next?.cancel()
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            // Ends the readings of the card.
            panel.contentView = nil
        }
        panel = nil
        row = nil
    }

    private func after(_ pause: Duration, _ action: @escaping () -> Void) {
        next?.cancel()
        if clicks == nil { clicks = watchInput() }
        next = Task {
            try? await Task.sleep(for: pause)
            if !Task.isCancelled { action() }
        }
    }

    /// Clicking a row, typing or scrolling means the user is done looking.
    private func watchInput() -> Any? {
        NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            if let self, event.window !== panel || panel == nil { hide() }
            return event
        }
    }

    private func show(_ card: AnyView, beside row: NSView) {
        hide()
        guard let window = row.window else { return }
        let panel = CardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.appearance = window.effectiveAppearance
        let content = CardHostingView(rootView: AnyView(
            card
                .background(Color.brandSelection, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.brandLine) }
                .background(PointerArea(entered: { [weak self] _ in self?.next?.cancel() }, left: { [weak self] in
                    self?.pointerLeft()
                }))
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: \.size) { [weak self] in self?.place($0) }
        ))
        content.sizingOptions = []
        content.safeAreaRegions = []
        panel.contentView = content
        self.panel = panel
        self.row = row
        clicks = watchInput()
        place(content.fittingSize)
        let appears = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if appears { panel.alphaValue = 0 }
        window.addChildWindow(panel, ordered: .above)
        guard appears else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    /// Beside the row with aligned top edges, and always completely on the screen.
    private func place(_ size: CGSize) {
        guard let panel, let row, let window = row.window, size.width > 0 else { return }
        let anchor = window.convertToScreen(row.convert(row.bounds, to: nil))
        let screen = window.screen?.visibleFrame ?? .infinite
        var origin = CGPoint(x: anchor.maxX + Self.distance, y: anchor.maxY - size.height)
        if origin.x + size.width > screen.maxX { origin.x = anchor.minX - Self.distance - size.width }
        origin.y = max(screen.minY + Self.distance, min(origin.y, screen.maxY - Self.distance - size.height))
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
    }
}

private final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel is never the key window, so its buttons have to accept the first click.
private final class CardHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

extension View {
    func hoverCard(_ hoverCard: HoverCard, @ViewBuilder content: @escaping () -> some View) -> some View {
        background(PointerArea(
            entered: { hoverCard.pointerEntered($0) { AnyView(content()) } },
            left: { hoverCard.pointerLeft() }
        ))
    }
}

/// Reports when the pointer enters and leaves the view it lies behind.
private struct PointerArea: NSViewRepresentable {
    let entered: (NSView) -> Void
    let left: () -> Void

    func makeNSView(context _: Context) -> PointerView { PointerView() }

    func updateNSView(_ view: PointerView, context _: Context) {
        view.entered = entered
        view.left = left
    }
}

final class PointerView: NSView {
    var entered: ((NSView) -> Void)?
    var left: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self
        ))
    }

    override func mouseEntered(with _: NSEvent) { entered?(self) }
    override func mouseExited(with _: NSEvent) { left?() }
}
