import AppKit
import SwiftUI

/// Lays out the panes of the open tab. Panes opened before stay attached but hidden, so their shells keep
/// running without drawing. A pane from before a restart starts its shell when its tab is first opened.
final class PaneAreaView: NSView {
    static let gap: CGFloat = 8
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
            let card = PaneCardView(pane: pane)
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
            view.onDoubleClick = { [weak self] in self?.store.active.resize($0.splitID, to: 0.5) }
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
            if !isVisible { completionMenu.close() }
        }
    }

    private static let findBarMargin: CGFloat = 8
    private static let findBarWidth: CGFloat = 340

    private let session: TerminalSession
    private var findBar: NSView?

    private let completionMenu: CompletionMenu
    private let completionPopup: CompletionPopup

    init(pane: Pane) {
        session = pane.session
        completionMenu = pane.shell.menu
        completionPopup = CompletionPopup(session: pane.session, menu: pane.shell.menu)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        addSubview(session.view)
        session.setVisible(true)
        observeSearch()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    private func observeSearch() {
        withObservationTracking {
            showFindBar(session.search.isOpen)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSearch() }
        }
    }

    private func showFindBar(_ isOpen: Bool) {
        guard isOpen != (findBar != nil) else { return }
        findBar?.removeFromSuperview()
        findBar = nil
        guard isOpen else { return }
        let bar = NSHostingView(rootView: FindBar(search: session.search) { [session] in
            session.search.close()
            session.focus()
        }.foregroundStyle(Color.brandText))
        bar.sizingOptions = []
        bar.safeAreaRegions = []
        findBar = bar
        addSubview(bar)
        needsLayout = true
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Palette.paneBackground.cgColor
        layer?.borderWidth = isMarked ? 1.5 : 1
        layer?.borderColor = (isMarked ? Palette.mutedText : Palette.line).cgColor
    }

    override func layout() {
        super.layout()
        // The word that the menu belongs to moves with the size.
        if session.view.frame != bounds { completionMenu.close() }
        session.view.frame = bounds
        let width = min(Self.findBarWidth, bounds.width - 2 * Self.findBarMargin)
        findBar?.frame = CGRect(
            x: bounds.width - Self.findBarMargin - width, y: bounds.height - Self.findBarMargin - FindBar.height,
            width: width, height: FindBar.height
        )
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

    var onDoubleClick: ((SplitTree.Divider) -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let divider { onDoubleClick?(divider) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let divider else { return }
        onDrag?(divider, event.locationInWindow)
    }
}
