import AppKit

/// Lays out the panes of the open tab. Panes opened before stay attached but hidden, so their shells keep
/// running without drawing. A pane from before a restart starts its shell when its tab is first opened.
final class PaneAreaView: NSView {
    private static let gap: CGFloat = 8
    private static let minimumPaneLength: CGFloat = 120

    private let store: WorkspaceStore
    private var cards: [UUID: PaneCardView] = [:]
    private var dividers: [PaneDividerView] = []
    private let emptyView: EmptyWorkspaceView
    private(set) var currentLayout = SplitTree.Layout()

    init(store: WorkspaceStore, onNewPane: @escaping () -> Void) {
        self.store = store
        emptyView = EmptyWorkspaceView(onNewPane: onNewPane)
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
        let visibleIDs = Set(open.tree?.paneIDs ?? [])
        let liveIDs = Set(panes.map(\.id))
        for (id, card) in cards where !liveIDs.contains(id) {
            card.removeFromSuperview()
            cards[id] = nil
        }
        for pane in panes where cards[pane.id] == nil && visibleIDs.contains(pane.id) {
            let card = PaneCardView(content: pane.session.view)
            cards[pane.id] = card
            addSubview(card)
        }

        for pane in panes where cards[pane.id] != nil {
            let isVisible = visibleIDs.contains(pane.id)
            cards[pane.id]?.isHidden = !isVisible
            cards[pane.id]?.isMarked = visibleIDs.count > 1 && open.focusedPaneID == pane.id
            pane.session.setVisible(isVisible)
        }
        emptyView.isHidden = open.tree != nil
        arrange()
        open.focusedPane?.session.focus()
    }

    private func arrange() {
        let area = bounds.insetBy(dx: Self.gap, dy: Self.gap)
        emptyView.frame = bounds
        guard area.width > 0, area.height > 0 else { return }
        currentLayout = store.active.tree?.layout(in: area, gap: Self.gap) ?? SplitTree.Layout()
        for (id, frame) in currentLayout.panes {
            cards[id]?.frame = frame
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

/// A rounded card around one terminal. The outline marks the pane that has the keyboard.
private final class PaneCardView: NSView {
    var isMarked = false {
        didSet { if isMarked != oldValue { needsDisplay = true } }
    }

    private let content: NSView

    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Palette.paneBackground.cgColor
        layer?.borderWidth = isMarked ? 1.5 : 0.5
        layer?.borderColor = (isMarked ? NSColor.controlAccentColor : .separatorColor).cgColor
    }

    override func layout() {
        super.layout()
        content.frame = bounds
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

private final class EmptyWorkspaceView: NSView {
    private let onNewPane: () -> Void

    init(onNewPane: @escaping () -> Void) {
        self.onNewPane = onNewPane
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: "No open terminal")
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .secondaryLabelColor
        let button = NSButton(title: "New Terminal", target: self, action: #selector(newPane))
        button.bezelStyle = .push
        button.controlSize = .large
        let stack = NSStackView(views: [label, button])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    @objc private func newPane() {
        onNewPane()
    }
}
