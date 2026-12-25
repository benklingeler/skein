import AppKit
import SwiftUI

final class MainWindowController: NSWindowController {
    private let store: WorkspaceStore
    private var paneArea: PaneAreaView?
    private let splitController = NSSplitViewController()

    init(store: WorkspaceStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        let paneArea = PaneAreaView(store: store) { [weak self] in self?.newTab(nil) }
        self.paneArea = paneArea
        splitController.splitView = PlainSplitView()
        splitController.splitView.isVertical = true
        splitController.addSplitViewItem(sidebarItem())
        splitController.addSplitViewItem(contentItem(paneArea))

        window.contentViewController = splitController
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.contentMinSize = NSSize(width: 640, height: 400)
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.delegate = self
        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.center()
        window.setFrameAutosaveName("main")
        observeTitle()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    /// Without a first responder, the window would give the keyboard to the first terminal it finds.
    override func showWindow(_ sender: Any?) {
        store.active.focusedPane?.session.focus()
        super.showWindow(sender)
    }

    private func sidebarItem() -> NSSplitViewItem {
        let sidebar = NSHostingView(rootView: SidebarView(store: store))
        sidebar.sizingOptions = []
        sidebar.safeAreaRegions = []
        let item = NSSplitViewItem(sidebarWithViewController: Self.belowToolbar(sidebar))
        item.minimumThickness = 220
        item.maximumThickness = 360
        item.titlebarSeparatorStyle = .none
        return item
    }

    private func contentItem(_ paneArea: PaneAreaView) -> NSSplitViewItem {
        let item = NSSplitViewItem(viewController: Self.belowToolbar(paneArea))
        item.titlebarSeparatorStyle = .none
        return item
    }

    private static func belowToolbar(_ view: NSView) -> NSViewController {
        let container = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.trailingAnchor),
        ])
        let controller = NSViewController()
        controller.view = container
        return controller
    }

    private func observeTitle() {
        withObservationTracking {
            window?.title = store.active.name
            window?.subtitle = store.active.focusedPane?.directory.abbreviatingHome ?? ""
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeTitle() }
        }
    }

    // MARK: - Actions

    @objc func newTab(_: Any?) { store.addTab() }
    @objc func splitRight(_: Any?) { store.split(.sideBySide) }
    @objc func splitDown(_: Any?) { store.split(.stacked) }
    @objc func nextPane(_: Any?) { store.focusPane(offset: 1) }
    @objc func previousPane(_: Any?) { store.focusPane(offset: -1) }

    @objc func openPane(_ sender: NSMenuItem) {
        let panes = store.panes
        if panes.indices.contains(sender.tag) { store.focus(panes[sender.tag]) }
    }

    @objc func openFile(_: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(filePath: store.active.focusedPane?.directory ?? store.active.folder)
        panel.beginSheetModal(for: window) { [store] response in
            guard response == .OK else { return }
            for url in panel.urls { store.openFile(FileReference(path: url.path(percentEncoded: false))) }
        }
    }

    @objc func closePane(_: Any?) {
        guard let pane = store.active.focusedPane else { return }
        guard pane.agent?.isBusy == true, let window else { return store.active.remove(pane.id) }
        let alert = NSAlert()
        alert.messageText = "Close this terminal?"
        alert.informativeText = "Claude is still working in it and will be stopped."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        let workspace = store.active
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { workspace.remove(pane.id) }
        }
    }

    @objc func openWorkspace(_ sender: NSMenuItem) {
        guard store.workspaces.indices.contains(sender.tag) else { return }
        store.open(store.workspaces[sender.tag])
    }

    @objc func focusLeft(_: Any?) { focusNeighbor(.left) }
    @objc func focusRight(_: Any?) { focusNeighbor(.right) }
    @objc func focusUp(_: Any?) { focusNeighbor(.up) }
    @objc func focusDown(_: Any?) { focusNeighbor(.down) }

    private func focusNeighbor(_ direction: SplitTree.Direction) {
        guard let current = store.active.focusedPaneID,
              let neighbor = paneArea?.currentLayout.neighbor(of: current, toward: direction)
        else { return }
        store.active.focus(neighbor)
    }

    @objc func increaseFontSize(_: Any?) { store.active.focusedPane?.session.perform(.increaseFontSize) }
    @objc func decreaseFontSize(_: Any?) { store.active.focusedPane?.session.perform(.decreaseFontSize) }
    @objc func resetFontSize(_: Any?) { store.active.focusedPane?.session.perform(.resetFontSize) }
    @objc func clearTerminal(_: Any?) { store.active.focusedPane?.session.perform(.clear) }
    @objc func toggleSidebar(_ sender: Any?) { splitController.toggleSidebar(sender) }
}

/// The pane cards already set the content apart from the sidebar.
private final class PlainSplitView: NSSplitView {
    override var dividerColor: NSColor { .clear }
    override var dividerThickness: CGFloat { 0 }
    override func drawDivider(in _: NSRect) {}
}

extension MainWindowController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openWorkspace):
            guard store.workspaces.indices.contains(item.tag) else { return false }
            let workspace = store.workspaces[item.tag]
            item.title = workspace.name
            item.state = workspace === store.active ? .on : .off
            return true
        case #selector(openPane):
            let panes = store.panes
            let pane = panes.indices.contains(item.tag) ? panes[item.tag] : nil
            item.title = pane?.displayTitle ?? "Terminal \(item.tag + 1)"
            item.state = pane != nil && pane?.id == store.active.focusedPaneID ? .on : .off
            return pane != nil
        case #selector(nextPane), #selector(previousPane):
            return store.panes.count > 1
        case #selector(closePane), #selector(clearTerminal),
             #selector(increaseFontSize), #selector(decreaseFontSize), #selector(resetFontSize):
            return store.active.focusedPane != nil
        case #selector(focusLeft), #selector(focusRight), #selector(focusUp), #selector(focusDown):
            return (store.active.tree?.paneIDs.count ?? 0) > 1
        default:
            return true
        }
    }
}

extension MainWindowController: NSWindowDelegate {
    func windowDidBecomeKey(_: Notification) { store.isWindowActive = true }
    func windowDidResignKey(_: Notification) { store.isWindowActive = false }

    func windowShouldClose(_: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }
}

extension MainWindowController: NSToolbarDelegate {
    private static let newTabItem = NSToolbarItem.Identifier("newTab")
    private static let splitRightItem = NSToolbarItem.Identifier("splitRight")
    private static let splitDownItem = NSToolbarItem.Identifier("splitDown")

    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace,
            Self.splitRightItem, Self.splitDownItem, Self.newTabItem,
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar _: Bool
    ) -> NSToolbarItem? {
        switch identifier {
        case Self.newTabItem:
            item(identifier, "New Tab", symbol: "plus", action: #selector(newTab))
        case Self.splitRightItem:
            item(identifier, "Split Right", symbol: "square.split.2x1", action: #selector(splitRight))
        case Self.splitDownItem:
            item(identifier, "Split Down", symbol: "square.split.1x2", action: #selector(splitDown))
        default:
            nil
        }
    }

    private func item(
        _ identifier: NSToolbarItem.Identifier, _ label: String, symbol: String, action: Selector
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }
}
