import AppKit

/// The sidebar beside the terminals: a list, or a narrow rail. In a narrow window it folds into the rail by itself;
/// in a wide one it is what the user chose last.
final class SidebarSplitController: NSSplitViewController {
    static let narrowWindow: CGFloat = 820
    static let railWidth: CGFloat = 60
    private static let listWidths: ClosedRange<CGFloat> = 200 ... 340
    private static let railKey = "sidebarIsRail"

    private(set) var isRail = false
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
        self.isNarrow = isNarrow
        fold(isNarrow || defaults.bool(forKey: Self.railKey))
    }

    func toggle() {
        fold(!isRail)
        if isNarrow == false { defaults.set(isRail, forKey: Self.railKey) }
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
    override var dividerColor: NSColor { .clear }
    override var dividerThickness: CGFloat { 0 }
    override func drawDivider(in _: NSRect) {}
}
