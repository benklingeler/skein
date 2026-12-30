import AppKit

/// The sidebar beside the terminals: a list, or a narrow rail. In a narrow window it folds into the rail by itself;
/// in a wide one it is what the user chose last.
final class SidebarSplitController: NSSplitViewController {
    static let narrowWindow: CGFloat = 820
    static let railWidth: CGFloat = 60
    private static let listWidths: ClosedRange<CGFloat> = 200 ... 340
    private static let railKey = "sidebarIsRail"

    private(set) var isRail = false
    var willFold: (() -> Void)?
    var onFold: (() -> Void)?

    private let sidebar: NSSplitViewItem
    private let defaults: UserDefaults
    private var isNarrow: Bool?
    private var listWidth: CGFloat = 232

    init(sidebar: NSViewController, content: NSViewController, defaults: UserDefaults) {
        self.sidebar = NSSplitViewItem(viewController: sidebar)
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
        splitView = PlainSplitView()
        splitView.isVertical = true
        self.sidebar.holdingPriority = .defaultLow + 10
        self.sidebar.canCollapse = false
        addSplitViewItem(self.sidebar)
        let content = NSSplitViewItem(viewController: content)
        content.minimumThickness = 160
        content.canCollapse = false
        addSplitViewItem(content)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override func viewDidLayout() {
        super.viewDidLayout()
        let isNarrow = view.bounds.width < Self.narrowWindow
        guard isNarrow != self.isNarrow else { return }
        let isFirst = self.isNarrow == nil
        self.isNarrow = isNarrow
        let rail = isNarrow || defaults.bool(forKey: Self.railKey)
        if rail != isRail, !isFirst { dissolveSidebar() }
        fold(rail)
    }

    func toggle() {
        dissolveSidebar()
        fold(!isRail)
        if isNarrow == false { defaults.set(isRail, forKey: Self.railKey) }
    }

    /// Lays a picture of the sidebar over the new one and fades it, because list and rail have no rows in common.
    private func dissolveSidebar() {
        willFold?()
        let view = sidebar.viewController.view
        guard !Motion.isReduced, view.window?.isVisible == true,
              let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: picture)
        let old = NSImageView(frame: view.bounds)
        old.image = NSImage(size: view.bounds.size)
        old.image?.addRepresentation(picture)
        view.addSubview(old)
        Motion.run(Motion.fade) {
            old.animator().alphaValue = 0
        } then: {
            old.removeFromSuperview()
        }
    }

    private func fold(_ rail: Bool) {
        if rail, !isRail, isNarrow != nil, Self.listWidths.contains(sidebar.viewController.view.frame.width) {
            listWidth = sidebar.viewController.view.frame.width
        }
        isRail = rail
        if rail {
            sidebar.minimumThickness = Self.railWidth
            sidebar.maximumThickness = Self.railWidth
        } else {
            sidebar.maximumThickness = Self.listWidths.upperBound
            sidebar.minimumThickness = Self.listWidths.lowerBound
        }
        splitView.setPosition(rail ? Self.railWidth : listWidth, ofDividerAt: 0)
        onFold?()
    }

    /// The divider is invisible, so it needs an area to grab.
    override func splitView(
        _: NSSplitView, effectiveRect _: NSRect, forDrawnRect drawn: NSRect, ofDividerAt _: Int
    ) -> NSRect {
        isRail ? .zero : drawn.insetBy(dx: -4, dy: 0)
    }
}

private final class PlainSplitView: NSSplitView {
    /// What glides from one side to the other is not cut off at the divider.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        subview.clipsToBounds = false
    }

    override var dividerColor: NSColor { .clear }
    override var dividerThickness: CGFloat { 0 }
    override func drawDivider(in _: NSRect) {}
}
