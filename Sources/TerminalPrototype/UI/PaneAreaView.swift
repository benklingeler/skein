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
    private var isEmpty = true
    /// Whether nothing shows through the terminals.
    var isSolid = true {
        didSet { for card in cards.values { card.isSolid = isSolid } }
    }
    /// The bar keeps the distance to the edge of the window by itself.
    var isAboveBar = false {
        didSet { if isAboveBar != oldValue { needsLayout = true } }
    }

    /// Whether the store changed since the last sync.
    private var isBehind = false
    private(set) var currentLayout = SplitTree.Layout()
    /// Where the terminals were in the window before it changed around them.
    private var oldPlaces: [UUID: CGRect] = [:]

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
        // The cards of new terminals come with the sync that is about to run, and it arranges them all.
        if !isBehind { arrange() }
    }

    /// Call it right before the area changes at once and not under the pointer. The next layout glides from there.
    func rememberPlaces() {
        oldPlaces = currentLayout.panes.mapValues { convert($0, to: nil) }
    }

    private var isOnScreen: Bool { window?.isVisible == true }

    private func observe() {
        // Not around the sync: what a new card reads, such as how far its terminal is scrolled, would start the next
        // one, and that gives the keyboard to the terminal.
        withObservationTracking {
            _ = (store.panes, store.active.selectedTab)
        } onChange: { [weak self] in
            MainActor.assumeIsolated { self?.isBehind = true }
            Task { @MainActor in self?.observe() }
        }
        sync()
    }

    /// Shows the open terminals now and gives the keyboard to the focused one.
    func sync() {
        isBehind = false
        let open = store.active
        let panes = store.panes
        let openIDs = Set(open.tree?.paneIDs ?? [])
        let liveIDs = Set(panes.map(\.id))
        for (id, card) in cards where !liveIDs.contains(id) {
            cards[id] = nil
            if card.isVisible, isOnScreen {
                card.fadeOut { card.removeFromSuperview() }
            } else {
                card.removeFromSuperview()
            }
        }
        for pane in panes where cards[pane.id] == nil && (openIDs.contains(pane.id) || pane.startsHidden) {
            let card = PaneCardView(pane: pane, settings: store.services.settings)
            card.isSolid = isSolid
            // A command that starts out of sight needs a width for its output.
            card.frame = CGRect(origin: .zero, size: bounds.size)
            cards[pane.id] = card
            addSubview(card)
        }
        showEmptyView(open.tree == nil)
        arrange(glides: !dividers.contains(where: \.isDragged))
        open.focusedPane?.session.focus()
    }

    private func showEmptyView(_ isShown: Bool) {
        guard isShown != isEmpty else { return }
        isEmpty = isShown
        if isShown {
            emptyView.endFade()
            emptyView.isHidden = false
        } else if isOnScreen {
            emptyView.fadeOut { [weak self] in
                if let self, !isEmpty { emptyView.isHidden = true }
            }
        } else {
            emptyView.isHidden = true
        }
    }

    /// Terminals that stay in view glide to their new places. The size of the window and a dragged divider already
    /// move with the pointer, so there only a new arrangement glides.
    private func arrange(glides: Bool = false) {
        // The toolbar and the sidebar already keep their distance on the other two sides.
        let area = CGRect(
            x: 0, y: 0, width: max(0, bounds.width - Self.gap), height: max(0, bounds.height - (isAboveBar ? 0 : Self.gap))
        )
        emptyView.frame = area
        let open = store.active
        let before = currentLayout
        if area.width > 0, area.height > 0 {
            currentLayout = open.focusedPaneID.flatMap { focused in
                open.selectedTab?.isZoomed == true
                    ? SplitTree.pane(focused).layout(in: area, gap: Self.gap)
                    : open.tree?.layout(in: area, gap: Self.gap, minimum: Self.minimumPane, focused: focused)
            } ?? SplitTree.Layout()
        }
        let isSplit = currentLayout.panes.count > 1
        let typesInAll = open.selectedTab?.typesInAll == true
        let places = oldPlaces.mapValues { convert($0, from: nil) }
        oldPlaces = [:]
        let glides = isOnScreen && (glides || !places.isEmpty || !currentLayout.isArranged(like: before))
        let staysInTab = !before.panes.keys.filter { currentLayout.panes[$0] != nil }.isEmpty
        for (id, card) in cards {
            if let frame = currentLayout.panes[id] {
                let old = before.panes[id] == nil
                    ? (staysInTab ? currentLayout.entrance(of: id) : nil) : places[id] ?? card.frame
                card.frame = frame
                if glides, let old { card.glide(from: old) }
            }
            card.show(currentLayout.panes[id] != nil, fades: isOnScreen)
            card.isMarked = isSplit && (open.focusedPaneID == id || typesInAll)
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

    private static let dividerStep: CGFloat = 40

    /// The divider that the keyboard moves: the closest one around the focused pane that can go in the direction.
    private func divider(toward direction: SplitTree.Direction) -> SplitTree.Divider? {
        let axis: SplitTree.Axis = direction == .left || direction == .right ? .sideBySide : .stacked
        guard let pane = store.active.focusedPaneID.flatMap({ currentLayout.panes[$0] }) else { return nil }
        return currentLayout.dividers.filter { $0.axis == axis && $0.area.contains(pane) }
            .min { $0.area.width * $0.area.height < $1.area.width * $1.area.height }
    }

    func canMoveDivider(_ direction: SplitTree.Direction) -> Bool { divider(toward: direction) != nil }

    func moveDivider(_ direction: SplitTree.Direction) {
        guard let divider = divider(toward: direction) else { return }
        let step = direction == .left || direction == .up ? -Self.dividerStep : Self.dividerStep
        move(divider, to: CGPoint(x: divider.frame.midX + step, y: divider.frame.midY + step))
    }

    private func drag(_ divider: SplitTree.Divider, to windowPoint: NSPoint) {
        move(divider, to: convert(windowPoint, from: nil))
    }

    private func move(_ divider: SplitTree.Divider, to point: CGPoint) {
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

    /// Else only the terminal draws a background, with the opacity from the settings.
    var isSolid = true {
        didSet { if isSolid != oldValue { needsDisplay = true } }
    }

    private(set) var isVisible = true
    private var drawnMark: Bool?

    private static let findBarMargin: CGFloat = 8
    private static let findBarWidth: CGFloat = 340

    private let session: TerminalSession
    private var findBar: NSView?

    private let completionMenu: CompletionMenu
    private let completionPopup: CompletionPopup

    private let progress: NSView
    private let linkHint: NSView
    private let pinnedCommand: NSView
    private let scrollbar: PaneScrollbar

    private let settings: AppSettings
    private var background = NSColor.clear

    init(pane: Pane, settings: AppSettings) {
        self.settings = settings
        session = pane.session
        progress = Self.overlay(ProgressLine(pane: pane))
        linkHint = Self.overlay(LinkHint(display: pane.session.display))
        pinnedCommand = PinnedCommandView(pinned: PinnedCommand(pane: pane))
        scrollbar = PaneScrollbar(session: pane.session)
        completionMenu = pane.shell.menu
        completionPopup = CompletionPopup(session: pane.session, shell: pane.shell)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        for view in [session.view, scrollbar, linkHint, pinnedCommand, progress] { addSubview(view) }
        session.setVisible(true)
        observeSearch()
        observeBackground()
    }

    private static func overlay(_ view: some View) -> NSView {
        let hosting = OverlayHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        return hosting
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    /// While the card glides, its text keeps the distance to the upper edge.
    override var isFlipped: Bool { true }

    /// Hides the card with a fade over the one that takes its place, which is there at once.
    func show(_ isShown: Bool, fades: Bool) {
        guard isShown != isVisible else { return }
        isVisible = isShown
        session.setVisible(isShown)
        if isShown {
            endFade()
            isHidden = false
            return
        }
        closePopups()
        if fades {
            fadeOut { [weak self] in
                if let self, !isVisible { isHidden = true }
            }
        } else {
            isHidden = true
        }
    }

    /// A question goes on without its hint, which comes back with the answer.
    private func closePopups() {
        completionMenu.close()
        completionPopup.hide()
    }

    private func observeBackground() {
        withObservationTracking {
            background = Palette.paneBackground(settings)
            needsDisplay = true
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeBackground() }
        }
    }

    private func observeSearch() {
        withObservationTracking {
            showFindBar(session.search.isOpen)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSearch() }
        }
    }

    private func showFindBar(_ isOpen: Bool) {
        guard isOpen != (findBar != nil) else { return }
        guard isOpen else {
            if let findBar { findBar.fadeOut { findBar.removeFromSuperview() } }
            findBar = nil
            needsLayout = true
            return
        }
        let bar = NSHostingView(rootView: FindBar(search: session.search) { [session] in
            session.search.close()
            session.focus()
        }.foregroundStyle(Color.brandText))
        bar.sizingOptions = []
        bar.safeAreaRegions = []
        findBar = bar
        addSubview(bar)
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard !Motion.isReduced else { return }
        bar.alphaValue = 0
        Motion.run(Motion.fade) { bar.animator().alphaValue = 1 }
        bar.glide(from: bar.frame.offsetBy(dx: 0, dy: -Self.findBarMargin))
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        if let drawnMark, drawnMark != isMarked, !Motion.isReduced {
            for (key, old) in [("borderColor", layer.borderColor as Any), ("borderWidth", layer.borderWidth)] {
                let fade = CABasicAnimation(keyPath: key)
                fade.fromValue = old
                fade.duration = Motion.fade
                layer.add(fade, forKey: key)
            }
        }
        drawnMark = isMarked
        layer.backgroundColor = isSolid ? background.cgColor : nil
        layer.borderWidth = isMarked ? markWidth : 1
        layer.borderColor = (isMarked ? Palette.mutedText : Palette.line).cgColor
    }

    /// 1.5 points in whole pixels. Of half a pixel, the screen would only draw the part in the round corners.
    private var markWidth: CGFloat {
        let scale = window?.backingScaleFactor ?? 2
        return (1.5 * scale).rounded(.down) / scale
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        // The word that they belong to moves with the size.
        if session.view.frame != bounds { closePopups() }
        session.view.frame = bounds
        progress.frame = CGRect(x: 0, y: 0, width: bounds.width, height: ProgressLine.height)
        scrollbar.frame = CGRect(
            x: bounds.width - PaneScrollbar.width, y: 0, width: PaneScrollbar.width, height: bounds.height
        )
        linkHint.frame = CGRect(
            x: Self.findBarMargin, y: bounds.height - Self.findBarMargin - LinkHint.height,
            width: max(0, bounds.width - 2 * Self.findBarMargin), height: LinkHint.height
        )
        let width = min(Self.findBarWidth, bounds.width - 2 * Self.findBarMargin)
        findBar?.frame = CGRect(
            x: bounds.width - Self.findBarMargin - width, y: Self.findBarMargin, width: width, height: FindBar.height
        )
        // Only beside the find bar. Two bars one below the other would hide too much of the text.
        pinnedCommand.isHidden = findBar != nil && bounds.width < 2 * Self.findBarWidth
        pinnedCommand.frame = CGRect(
            x: Self.findBarMargin, y: Self.findBarMargin,
            width: max(0, bounds.width - 2 * Self.findBarMargin - (findBar == nil ? 0 : width + Self.findBarMargin)),
            height: findBar == nil ? PinnedCommandBar.height : FindBar.height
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

    private(set) var isDragged = false

    override func mouseDragged(with event: NSEvent) {
        guard let divider else { return }
        isDragged = true
        onDrag?(divider, event.locationInWindow)
    }

    override func mouseUp(with _: NSEvent) {
        isDragged = false
    }
}
