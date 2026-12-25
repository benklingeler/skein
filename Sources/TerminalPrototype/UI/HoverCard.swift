import AppKit
import SwiftUI

/// Shows a card beside the row under the pointer. The card never takes the keyboard from the terminal and stays
/// open while the pointer is on it, so its buttons can be reached. From row to row, the open card moves along.
final class HoverCard {
    private static let delay = Duration.milliseconds(500)
    private static let grace = Duration.milliseconds(250)
    private static let distance: CGFloat = 8

    private(set) var panel: NSPanel?
    private var content: NSView?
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
        panel?.fadeOut()
        panel = nil
        content = nil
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
        guard let window = row.window else { return hide() }
        if panel?.parent !== window { hide() }
        let panel = panel ?? makePanel(over: window)
        let content = CardHostingView(rootView: AnyView(
            card
                .background(PointerArea(entered: { [weak self] _ in self?.next?.cancel() }, left: { [weak self] in
                    self?.pointerLeft()
                }))
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: \.size) { [weak self, weak row] size in
                    if let self, let row, row === self.row { place(size) }
                }
        ))
        content.safeAreaRegions = []
        let size = content.fittingSize
        content.sizingOptions = []
        let old = self.content
        panel.contentView?.addSubview(content)
        self.panel = panel
        self.content = content
        self.row = row
        if clicks == nil { clicks = watchInput() }
        place(size)
        guard let old else { return panel.fadeIn(over: window) }
        if !Motion.isReduced { content.alphaValue = 0 }
        Motion.run(Motion.fade) {
            old.animator().alphaValue = 0
            content.animator().alphaValue = 1
        } then: {
            old.removeFromSuperview()
        }
    }

    private func makePanel(over window: NSWindow) -> NSPanel {
        let panel = CardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.appearance = window.effectiveAppearance
        panel.contentView = CardSheet()
        return panel
    }

    /// Beside the row with aligned top edges, and always completely on the screen.
    private func place(_ size: CGSize) {
        guard let panel, let row, let window = row.window, size.width > 0 else { return }
        content?.frame = CGRect(origin: .zero, size: size)
        let anchor = window.convertToScreen(row.convert(row.bounds, to: nil))
        let screen = window.screen?.visibleFrame ?? .infinite
        var origin = CGPoint(x: anchor.maxX + Self.distance, y: anchor.maxY - size.height)
        if origin.x + size.width > screen.maxX { origin.x = anchor.minX - Self.distance - size.width }
        origin.y = max(screen.minY + Self.distance, min(origin.y, screen.maxY - Self.distance - size.height))
        let frame = CGRect(origin: origin, size: size)
        guard panel.parent != nil else { return panel.setFrame(frame, display: true) }
        Motion.run(Motion.move) {
            panel.animator().setFrame(frame, display: true)
        } then: {
            panel.invalidateShadow()
        }
    }
}

private final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What a card lies on. It has the size of the panel, so a card that grows is uncovered from the top.
private final class CardSheet: NSView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override func updateLayer() {
        layer?.backgroundColor = Palette.selection.cgColor
        layer?.borderColor = Palette.line.cgColor
    }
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
