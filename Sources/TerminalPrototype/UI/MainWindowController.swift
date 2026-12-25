import AppKit
import SwiftUI

final class MainWindowController: NSWindowController {
    private let store: WorkspaceStore
    private let paneArea: PaneAreaView
    private let splitController: SidebarSplitController
    private let titleLeading: NSLayoutConstraint
    var onActive: (() -> Void)?

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        weak var controller: MainWindowController?
        paneArea = PaneAreaView(
            store: store, onNewPane: { controller?.newTab(nil) }, onOpenFile: { controller?.openFile(nil) }
        )
        let content = Self.belowToolbar(paneArea)
        titleLeading = Self.placeTitle(Self.hosting(TitleView(store: store)), over: content.view)
        splitController = SidebarSplitController(
            sidebar: Self.belowToolbar(Self.hosting(SidebarView(store: store))), content: content, defaults: defaults
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        controller = self

        window.contentViewController = splitController
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.contentMinSize = NSSize(width: 380, height: 280)
        window.backgroundColor = Palette.frame
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.delegate = self
        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        splitController.onFold = { [weak self] in self?.alignTitle() }
        alignTitle()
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

    /// The title starts where the terminals start. A rail is narrower than the window buttons, so it follows them then.
    private func alignTitle() {
        titleLeading.constant = splitController.isRail ? 72 : 4
    }

    private static func placeTitle(_ title: NSView, over content: NSView) -> NSLayoutConstraint {
        title.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(title)
        let leading = title.leadingAnchor.constraint(equalTo: content.leadingAnchor)
        NSLayoutConstraint.activate([
            leading,
            title.topAnchor.constraint(equalTo: content.topAnchor),
            title.bottomAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            // Room for the toolbar buttons.
            title.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -124),
        ])
        return leading
    }

    private static func hosting(_ view: some View) -> NSView {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        return hosting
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
            window?.title = store.title
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeTitle() }
        }
    }

    // MARK: - Actions

    @objc func newTab(_: Any?) { store.addTab() }
    @objc func newWorkspace(_: Any?) { store.addWorkspace() }
    @objc func splitRight(_: Any?) { store.split(.sideBySide) }
    @objc func splitDown(_: Any?) { store.split(.stacked) }
    @objc func nextPane(_: Any?) { store.focusPane(offset: 1) }
    @objc func previousPane(_: Any?) { store.focusPane(offset: -1) }

    @objc func nextWaitingPane(_: Any?) {
        if let pane = store.nextWaitingPane { store.focus(pane) }
    }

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
        let work = RunningWork(in: [pane])
        guard !work.isEmpty, let window else { return store.active.remove(pane.id) }
        let alert = NSAlert()
        alert.messageText = "Close this terminal?"
        alert.informativeText = work.closeText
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
        guard let current = store.active.focusedPaneID else { return }
        if let neighbor = paneArea.currentLayout.neighbor(of: current, toward: direction) {
            store.active.focus(neighbor)
        } else if paneArea.currentLayout.panes.count == 1, let ids = store.active.tree?.paneIDs,
                  let index = ids.firstIndex(of: current) {
            // The window is too small for the split and shows one half at a time.
            let next = index + (direction == .left || direction == .up ? -1 : 1)
            if ids.indices.contains(next) { store.active.focus(ids[next]) }
        }
    }

    @objc func increaseFontSize(_: Any?) { store.active.focusedPane?.session.perform(.increaseFontSize) }
    @objc func decreaseFontSize(_: Any?) { store.active.focusedPane?.session.perform(.decreaseFontSize) }
    @objc func resetFontSize(_: Any?) { store.active.focusedPane?.session.perform(.resetFontSize) }
    @objc func clearTerminal(_: Any?) { store.active.focusedPane?.session.perform(.clear) }
    @objc func toggleSidebar(_: Any?) { splitController.toggle() }
}

extension MainWindowController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openWorkspace):
            guard store.workspaces.indices.contains(item.tag) else {
                item.title = "Workspace \(item.tag + 1)"
                item.state = .off
                return false
            }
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
        case #selector(toggleSidebar):
            item.title = splitController.isRail ? "Unfold Sidebar" : "Fold Sidebar"
            return true
        case #selector(nextPane), #selector(previousPane):
            return store.panes.count > 1
        case #selector(nextWaitingPane):
            return store.nextWaitingPane != nil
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
    func windowDidBecomeKey(_: Notification) {
        store.isWindowActive = true
        onActive?()
    }

    func windowDidResignKey(_: Notification) { store.isWindowActive = false }

    func windowShouldClose(_: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }
}

extension MainWindowController: NSToolbarDelegate {
    private static let foldItem = NSToolbarItem.Identifier("foldSidebar")
    private static let newTabItem = NSToolbarItem.Identifier("newTab")
    private static let splitRightItem = NSToolbarItem.Identifier("splitRight")
    private static let splitDownItem = NSToolbarItem.Identifier("splitDown")

    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            Self.foldItem, .flexibleSpace,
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
        case Self.foldItem:
            item(identifier, "Fold or Unfold Sidebar", symbol: "sidebar.leading", action: #selector(toggleSidebar))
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
