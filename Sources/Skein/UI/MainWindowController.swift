import AppKit
import SwiftUI

final class MainWindowController: NSWindowController {
    let store: WorkspaceStore
    private let paneArea: PaneAreaView
    private let splitController: SidebarSplitController
    private let backdrop: BackdropController
    private let title = GlidingView()
    private let titleLeading: NSLayoutConstraint
    private let titleTrailing: NSLayoutConstraint
    let quickSearch = QuickSearchPanel()
    let gitFocus: GitFocus
    let gitPanel = GitPanel()
    /// Under which macOS keeps the place of the window.
    let name: String
    /// All windows of the app, or nil for one that stands alone.
    private(set) weak var windows: AppWindows?
    var onActive: (() -> Void)?

    init(
        store: WorkspaceStore, name: String = "main", windows: AppWindows? = nil, defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.name = name
        self.windows = windows
        weak var controller: MainWindowController?
        paneArea = PaneAreaView(
            store: store, onNewPane: { controller?.newTab(nil) }, onOpenFile: { controller?.openFile(nil) }
        )
        gitFocus = GitFocus(store: store)
        let bar = GitBar(focus: gitFocus, actions: Self.barActions { controller })
        let content = Self.belowToolbar(BarArea(paneArea, bar: bar, settings: store.services.settings))
        let titleText = Self.hosting(TitleView(store: store))
        titleText.autoresizingMask = [.width, .height]
        title.addSubview(titleText)
        (titleLeading, titleTrailing) = Self.placeTitle(title, over: content.view)
        let sidebar = SidebarView(store: store) { controller?.newWorkspaceInFolder(nil) }
        splitController = SidebarSplitController(
            sidebar: Self.belowToolbar(Self.hosting(sidebar)), content: content, defaults: defaults
        )
        backdrop = BackdropController(content: splitController)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        controller = self

        window.contentViewController = backdrop
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.contentMinSize = NSSize(width: 380, height: 280)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        // The sidebar has the tabs. Those of macOS would cover the title.
        window.tabbingMode = .disallowed
        window.delegate = self
        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.addTitlebarAccessoryViewController(TitleButtons(store: store, actions: .init(
            splitRight: { controller?.splitRight(nil) },
            splitDown: { controller?.splitDown(nil) },
            newTab: { controller?.newTab(nil) },
            zoom: { controller?.zoomSplit(nil) },
            typeInAll: { controller?.typeInAllSplits(nil) }
        )).accessory())
        store.makeTerminalMenu = { controller?.terminalMenu() ?? NSMenu() }
        store.bringForward = { controller?.bringForward() }
        store.otherWindows = { [weak store, weak windows] in store.flatMap { windows?.others(than: $0) } ?? [] }
        store.moveToWindow = { [weak store, weak windows] workspace, other in
            guard let store else { return }
            if let other {
                windows?.move(workspace, from: store, to: other)
            } else {
                windows?.move(workspace, from: store)
            }
        }
        splitController.willFold = { [paneArea, title] in
            paneArea.rememberPlaces()
            title.rememberPlace()
        }
        splitController.onFold = { [weak self] in self?.alignTitle() }
        alignTitle()
        window.center()
        window.setFrameAutosaveName(name)
        observeTitle()
        observeOpacity()
        connectGit()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    /// A window that comes to the front focuses the terminal that has its keyboard. Without one it takes the first that
    /// it finds, and one from before the last change would open its own workspace again.
    override func showWindow(_ sender: Any?) {
        paneArea.sync()
        super.showWindow(sender)
    }

    /// The title starts where the terminals start. A rail is narrower than the window buttons, so it follows them then.
    private func alignTitle() {
        titleLeading.constant = splitController.isRail ? 72 : 4
    }

    private static func placeTitle(
        _ title: NSView, over content: NSView
    ) -> (leading: NSLayoutConstraint, trailing: NSLayoutConstraint) {
        title.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(title)
        let leading = title.leadingAnchor.constraint(equalTo: content.leadingAnchor)
        let trailing = title.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        NSLayoutConstraint.activate([
            leading,
            title.topAnchor.constraint(equalTo: content.topAnchor),
            title.bottomAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            trailing,
        ])
        return (leading, trailing)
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
            titleTrailing.constant = -(TitleButtons.width(for: store.active.selectedTab) + PaneAreaView.gap)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeTitle() }
        }
    }

    private func observeOpacity() {
        withObservationTracking {
            showOpacity()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeOpacity() }
        }
    }

    /// In full screen there is only black behind the window, so it is solid there.
    private func showOpacity() {
        let settings = store.services.settings
        let isSolid = settings.opacity == 100 || isFullScreen
        window?.isOpaque = isSolid
        window?.backgroundColor = isSolid ? Palette.frame : .clear
        backdrop.frameOpacity = isSolid ? nil : settings.layerOpacity
        paneArea.isSolid = isSolid
    }

    private var isFullScreen = false {
        didSet { showOpacity() }
    }

    // MARK: - Actions

    @objc func newTab(_: Any?) { store.addTab() }
    @objc func newWorkspace(_: Any?) { store.addWorkspace() }

    /// Starts beside the open folder, where other projects usually are.
    @objc func newWorkspaceInFolder(_: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "The new workspace starts its terminals in this folder."
        panel.prompt = "Choose"
        let folder = store.active.folder
        panel.directoryURL = URL(
            filePath: folder.abbreviatingHome == "~" ? folder : (folder as NSString).deletingLastPathComponent,
            directoryHint: .isDirectory
        )
        panel.beginSheetModal(for: window) { [store] response in
            if response == .OK, let folder = panel.url { store.addWorkspace(folder: folder.path) }
        }
    }

    @objc func splitRight(_: Any?) { store.split(.sideBySide) }
    @objc func splitDown(_: Any?) { store.split(.stacked) }
    @objc func nextPane(_: Any?) { store.focusPane(offset: 1) }
    @objc func previousPane(_: Any?) { store.focusPane(offset: -1) }

    @objc func newWindow(_: Any?) { windows?.open(folder: store.active.focusedPane?.directory ?? store.active.folder) }
    @objc func moveWorkspaceToNewWindow(_: Any?) { windows?.move(store.active, from: store) }

    @objc func moveWorkspaceToWindow(_ sender: NSMenuItem) {
        if let other = sender.representedObject as? WorkspaceStore { store.moveToWindow?(store.active, other) }
    }

    /// Whether the window stays over those of all other apps.
    private var isKeptInFront: Bool { window?.level == .floating }

    @objc func keepInFront(_: Any?) { window?.level = isKeptInFront ? .normal : .floating }

    /// A window that was never shown stays where it is.
    private func bringForward() {
        guard let window, window.isVisible || window.isMiniaturized, !window.isKeyWindow else { return }
        paneArea.sync()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private var nextWaiting: (store: WorkspaceStore, pane: Pane)? {
        windows?.nextWaiting(from: store) ?? store.nextWaiting()
    }

    @objc func nextWaitingPane(_: Any?) {
        if let next = nextWaiting { next.store.show(next.pane) }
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

    /// Another window in front, such as the settings or a form on this one, which the keys for closing mean then.
    private var otherWindow: NSWindow? { NSApp.keyWindow.flatMap { closes($0) ? $0 : nil } }

    /// Whether the keys for closing mean a window and not the terminal. A form that waits for an answer only beeps.
    func closes(_ other: NSWindow) -> Bool { other !== window && !(other is KeyPanel) }

    @objc func closePane(_: Any?) {
        if let otherWindow { return otherWindow.performClose(nil) }
        if let pane = store.active.focusedPane { store.close(pane, askingIn: window) } else { store.close(store.active) }
    }

    @objc func closeWorkspace(_: Any?) { store.close(store.active, askingIn: window) }

    @objc func reopenClosed(_: Any?) { store.reopen() }

    @objc func renameTerminal(_: Any?) {
        if splitController.isRail { splitController.toggle() }
        store.active.isFolded = false
        store.active.focusedPane?.isRenaming = true
    }

    @objc func renameWorkspace(_: Any?) {
        if splitController.isRail { splitController.toggle() }
        store.active.isRenaming = true
    }

    @objc func moveTabUp(_: Any?) { store.moveTab(-1) }
    @objc func moveTabDown(_: Any?) { store.moveTab(1) }

    @objc func evenOutSplits(_: Any?) { store.active.evenOutSplits() }
    @objc func zoomSplit(_: Any?) { store.active.toggleZoom() }
    @objc func typeInAllSplits(_: Any?) { store.active.toggleTypingInAll() }
    @objc func moveDividerLeft(_: Any?) { paneArea.moveDivider(.left) }
    @objc func moveDividerRight(_: Any?) { paneArea.moveDivider(.right) }
    @objc func moveDividerUp(_: Any?) { paneArea.moveDivider(.up) }
    @objc func moveDividerDown(_: Any?) { paneArea.moveDivider(.down) }

    @objc func installAgentHooks(_: Any?) { store.addTab(running: .install) }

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
    @objc func find(_: Any?) { store.active.focusedPane?.session.search.open() }
    @objc func findNext(_: Any?) { store.active.focusedPane?.session.search.next() }
    @objc func findPrevious(_: Any?) { store.active.focusedPane?.session.search.previous() }
    @objc func clearTerminal(_: Any?) { store.active.focusedPane?.session.perform(.clear) }
    @objc func toggleSidebar(_: Any?) { splitController.toggle() }

    /// Hides the app while it is in front, and otherwise brings its window to the space that the user is in.
    func toggleApp() {
        guard let window else { return }
        if NSApp.isActive, !window.isMiniaturized { return NSApp.hide(nil) }
        NSApp.unhide(nil)
        let behavior = window.collectionBehavior
        window.collectionBehavior.insert(.moveToActiveSpace)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // The user asked for it with keys that only this app has, so it may take the front.
        NSApp.activate(ignoringOtherApps: true)
        window.collectionBehavior = behavior
    }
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
            return nextWaiting != nil
        case #selector(newWindow):
            return windows != nil
        case #selector(moveWorkspaceToNewWindow):
            return windows != nil && store.workspaces.count > 1
        case #selector(keepInFront):
            item.state = isKeptInFront ? .on : .off
            return true
        case #selector(findNext), #selector(findPrevious):
            return store.active.focusedPane?.session.search.needle.isEmpty == false
        case #selector(reopenClosed):
            item.title = if case .workspace = store.closed.last { "Reopen Closed Workspace" } else {
                "Reopen Closed Terminal"
            }
            return store.closed.last != nil
        case #selector(moveTabUp):
            return store.canMoveTab(-1)
        case #selector(moveTabDown):
            return store.canMoveTab(1)
        case #selector(closePane):
            let closesTerminal = otherWindow != nil || store.active.focusedPane != nil
            item.title = closesTerminal ? "Close Terminal" : "Close Empty Workspace"
            return closesTerminal || store.workspaces.count > 1
        case #selector(closeWorkspace):
            return store.workspaces.count > 1
        case #selector(clearTerminal), #selector(find), #selector(renameTerminal),
             #selector(increaseFontSize), #selector(decreaseFontSize), #selector(resetFontSize):
            return store.active.focusedPane != nil
        case #selector(focusLeft), #selector(focusRight), #selector(focusUp), #selector(focusDown),
             #selector(evenOutSplits):
            return store.active.selectedTab?.isSplit == true
        case #selector(zoomSplit):
            item.state = store.active.selectedTab?.isZoomed == true ? .on : .off
            return store.active.selectedTab?.isSplit == true
        case #selector(typeInAllSplits):
            item.state = store.active.selectedTab?.typesInAll == true ? .on : .off
            return store.active.selectedTab?.isSplit == true
        case #selector(moveDividerLeft), #selector(moveDividerRight):
            return paneArea.canMoveDivider(.left)
        case #selector(moveDividerUp), #selector(moveDividerDown):
            return paneArea.canMoveDivider(.up)
        default:
            return canPerformCommand(item) ?? canPerformGit(item) ?? true
        }
    }
}

extension MainWindowController: NSWindowDelegate {
    func windowDidBecomeKey(_: Notification) {
        store.isWindowActive = true
        windows?.makeCurrent(self)
        gitFocus.windowBecameKey()
        onActive?()
    }

    func windowDidChangeOcclusionState(_: Notification) {
        gitFocus.isVisible = window?.occlusionState.contains(.visible) == true
    }

    func windowDidResignKey(_: Notification) { store.isWindowActive = false }

    func windowWillEnterFullScreen(_: Notification) { isFullScreen = true }
    func windowDidFailToEnterFullScreen(_: NSWindow) { isFullScreen = false }
    func windowWillExitFullScreen(_: Notification) { isFullScreen = false }
    func windowDidFailToExitFullScreen(_: NSWindow) { isFullScreen = true }

    func windowShouldClose(_: NSWindow) -> Bool {
        if let windows { return windows.shouldClose(self) }
        NSApp.terminate(nil)
        return false
    }

    func windowWillClose(_: Notification) {
        quickSearch.close()
        gitPanel.close()
        gitFocus.isVisible = false
        windows?.closed(self)
    }
}

extension MainWindowController: NSToolbarDelegate {
    private static let foldItem = NSToolbarItem.Identifier("foldSidebar")

    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.foldItem] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar _: Bool
    ) -> NSToolbarItem? {
        guard identifier == Self.foldItem else { return nil }
        let label = "Fold or Unfold Sidebar"
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: "sidebar.leading", accessibilityDescription: label)
        item.isBordered = true
        item.target = self
        item.action = #selector(toggleSidebar)
        return item
    }
}
