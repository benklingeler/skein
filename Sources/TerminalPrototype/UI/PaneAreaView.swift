import AppKit
import SwiftUI

/// Lays out the panes of the open tab. Panes opened before stay attached but hidden, so their shells keep
/// running without drawing. A pane from before a restart starts its shell when its tab is first opened.
final class PaneAreaView: NSView {
    private static let gap: CGFloat = 8
    private static let minimumPane = CGSize(width: 220, height: 110)
    private static let minimumPaneLength: CGFloat = 120

    private let store: WorkspaceStore
    private var cards: [UUID: PaneCardView] = [:]
    private var dividers: [PaneDividerView] = []
    private let emptyView: NSView
    private(set) var currentLayout = SplitTree.Layout()

    init(store: WorkspaceStore, onNewPane: @escaping () -> Void, onOpenFile: @escaping () -> Void) {
        self.store = store
        let emptyView = NSHostingView(rootView: EmptyWorkspaceView(newTerminal: onNewPane, openFile: onOpenFile))
        emptyView.sizingOptions = []
        emptyView.safeAreaRegions = []
        self.emptyView = emptyView
        super.init(frame: .zero)
        addSubview(emptyView)
        observe()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        arrange()
    }

    private func observe() {
        withObservationTracking {
            sync()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func sync() {
        let open = store.active
        let panes = store.panes
        let openIDs = Set(open.tree?.paneIDs ?? [])
        let liveIDs = Set(panes.map(\.id))
        for (id, card) in cards where !liveIDs.contains(id) {
            card.removeFromSuperview()
            cards[id] = nil
        }
        for pane in panes where cards[pane.id] == nil && openIDs.contains(pane.id) {
            let card = PaneCardView(session: pane.session)
            cards[pane.id] = card
            addSubview(card)
        }
        emptyView.isHidden = open.tree != nil
        arrange()
        open.focusedPane?.session.focus()
    }

    private func arrange() {
        // The toolbar and the sidebar already keep their distance on the other two sides.
        let area = CGRect(
            x: 0, y: 0, width: max(0, bounds.width - Self.gap), height: max(0, bounds.height - Self.gap)
        )
        emptyView.frame = area
        let open = store.active
        if area.width > 0, area.height > 0 {
            currentLayout = open.focusedPaneID.flatMap {
                open.tree?.layout(in: area, gap: Self.gap, minimum: Self.minimumPane, focused: $0)
            } ?? SplitTree.Layout()
        }
        let isSplit = currentLayout.panes.count > 1
        for (id, card) in cards {
            if let frame = currentLayout.panes[id] { card.frame = frame }
            card.isVisible = currentLayout.panes[id] != nil
            card.isMarked = isSplit && open.focusedPaneID == id
        }
        arrangeDividers()
    }

    private func arrangeDividers() {
        while dividers.count > currentLayout.dividers.count {
            dividers.removeLast().removeFromSuperview()
        }
        while dividers.count < currentLayout.dividers.count {
            let view = PaneDividerView()
            view.onDrag = { [weak self] divider, point in self?.drag(divider, to: point) }
            dividers.append(view)
            addSubview(view)
        }
        for (view, divider) in zip(dividers, currentLayout.dividers) {
            view.divider = divider
            view.frame = divider.frame
        }
    }

    private func drag(_ divider: SplitTree.Divider, to windowPoint: NSPoint) {
        let point = convert(windowPoint, from: nil)
        let length: CGFloat
        let position: CGFloat
        switch divider.axis {
        case .sideBySide: (length, position) = (divider.area.width, point.x - divider.area.minX)
        case .stacked: (length, position) = (divider.area.height, point.y - divider.area.minY)
        }
        let usable = length - Self.gap
        let minimum = min(Self.minimumPaneLength, usable / 2)
        let first = min(max(position - Self.gap / 2, minimum), usable - minimum)
        store.active.resize(divider.splitID, to: first / usable)
    }
}

/// A rounded sheet with one terminal. The outline marks the pane that has the keyboard.
private final class PaneCardView: NSView {
    var isMarked = false {
        didSet { if isMarked != oldValue { needsDisplay = true } }
    }

    var isVisible = true {
        didSet {
            guard isVisible != oldValue else { return }
            isHidden = !isVisible
            session.setVisible(isVisible)
        }
    }

    private let session: TerminalSession

    init(session: TerminalSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        addSubview(session.view)
        session.setVisible(true)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Palette.paneBackground.cgColor
        layer?.borderWidth = isMarked ? 1.5 : 1
        layer?.borderColor = (isMarked ? Palette.mutedText : Palette.line).cgColor
    }

    override func layout() {
        super.layout()
        session.view.frame = bounds
    }
}

private final class PaneDividerView: NSView {
    var divider: SplitTree.Divider? {
        didSet { if divider?.axis != oldValue?.axis { window?.invalidateCursorRects(for: self) } }
    }

    var onDrag: ((SplitTree.Divider, NSPoint) -> Void)?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: divider?.axis == .stacked ? .resizeUpDown : .resizeLeftRight)
    }

    override func mouseDown(with _: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let divider else { return }
        onDrag?(divider, event.locationInWindow)
    }
}
