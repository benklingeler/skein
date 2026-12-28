import Foundation
import Observation

/// A named folder with its tabs. A tab fills the window with one pane, or with several after a split.
@Observable
final class Workspace: Identifiable {
    struct Tab: Codable, Equatable {
        var tree: SplitTree
        var focusedPaneID: UUID
        /// Whether the focused pane has the whole window for a while.
        var isZoomed = false
        /// Whether all panes get what is typed into one of them.
        var typesInAll = false

        /// The rest does not outlive the app.
        private enum CodingKeys: CodingKey {
            case tree, focusedPaneID
        }

        var isSplit: Bool { if case .split = tree { true } else { false } }
    }

    let id = UUID()
    var name: String
    /// Whether the user chose the name. Any other name follows the folder.
    var hasOwnName: Bool
    var folder: String { didSet { if folder != oldValue { lookAtFolder() } } }
    /// Names that fit the folder, the best one first.
    private(set) var proposedNames: [String] = []
    @ObservationIgnored private(set) var nameSearch: Task<Void, Never>?
    /// A name for a new folder, offered in place of the user's own one until they take or drop it.
    var offeredName: String?
    /// Whether the sidebar shows a field for the name.
    var isRenaming = false
    /// The icon of the project in the folder, if it has one.
    private(set) var icon: ProjectIcon?
    @ObservationIgnored private(set) var iconSearch: Task<Void, Never>?
    /// Whether the sidebar shows only the name and not the terminals.
    var isFolded: Bool
    private(set) var tabs: [Tab]
    private(set) var selectedIndex: Int
    /// All panes in the order of the tabs.
    private(set) var panes: [Pane]

    init(
        name: String, hasOwnName: Bool = true, folder: String, isFolded: Bool = false,
        tabs: [Tab] = [], selectedIndex: Int = 0, panes: [Pane] = []
    ) {
        self.name = name
        self.hasOwnName = hasOwnName
        self.folder = folder
        self.isFolded = isFolded
        self.tabs = tabs
        self.selectedIndex = tabs.indices.contains(selectedIndex) ? selectedIndex : 0
        self.panes = panes
        sortPanes()
        lookAtFolder()
    }

    private func lookAtFolder() {
        nameSearch?.cancel()
        iconSearch?.cancel()
        guard !folder.isEmpty else { return }
        // The path alone gives a name at once, the project may have a better one.
        proposedNames = [ProjectName.fromPath(URL(filePath: folder, directoryHint: .isDirectory))]
        nameSearch = Task { [weak self, folder] in
            let names = await ProjectName.proposals(for: folder)
            if !Task.isCancelled { self?.proposedNames = names }
        }
        iconSearch = Task { [weak self, folder] in
            let icon = await ProjectIcon.find(for: folder)
            if !Task.isCancelled { self?.icon = icon }
        }
    }

    var selectedTab: Tab? { tabs.indices.contains(selectedIndex) ? tabs[selectedIndex] : nil }
    var tree: SplitTree? { selectedTab?.tree }
    var focusedPaneID: UUID? { selectedTab?.focusedPaneID }
    var focusedPane: Pane? { pane(focusedPaneID) }

    /// The panes of each tab. A tab with several is a split.
    var panesByTab: [[Pane]] {
        tabs.map { tab in tab.tree.paneIDs.compactMap { pane($0) } }
    }

    func pane(_ id: UUID?) -> Pane? {
        panes.first { $0.id == id }
    }

    func addTab(with pane: Pane) {
        tabs.append(Tab(tree: .pane(pane.id), focusedPaneID: pane.id))
        selectedIndex = tabs.count - 1
        panes.append(pane)
        isFolded = false
    }

    func split(_ axis: SplitTree.Axis, adding pane: Pane) {
        guard var tab = selectedTab else { return addTab(with: pane) }
        isFolded = false
        tab.tree = tab.tree.splitting(tab.focusedPaneID, along: axis, adding: pane.id)
        tab.focusedPaneID = pane.id
        tab.isZoomed = false
        tabs[selectedIndex] = tab
        panes.append(pane)
        sortPanes()
    }

    /// Removes a pane and focuses the one that takes its place, or the neighboring tab after the last one.
    func remove(_ id: UUID) {
        guard let index = tabIndex(of: id) else { return }
        let siblings = tabs[index].tree.paneIDs
        panes.removeAll { $0.id == id }
        if let tree = tabs[index].tree.removing(id) {
            tabs[index].tree = tree
            if tabs[index].focusedPaneID == id, let position = siblings.firstIndex(of: id) {
                tabs[index].focusedPaneID = tree.paneIDs[min(position, tree.paneIDs.count - 1)]
            }
            if !tabs[index].isSplit { (tabs[index].isZoomed, tabs[index].typesInAll) = (false, false) }
        } else {
            tabs.remove(at: index)
            if index < selectedIndex || selectedIndex == tabs.count { selectedIndex = max(0, selectedIndex - 1) }
        }
    }

    func tab(of pane: UUID) -> (index: Int, tab: Tab)? {
        tabIndex(of: pane).map { ($0, tabs[$0]) }
    }

    /// Brings back a pane that was removed: into its split if the rest of that is still together, or as a tab.
    func putBack(_ pane: Pane, tab old: Tab, at index: Int) {
        panes.append(pane)
        let rest = Set(old.tree.paneIDs).subtracting([pane.id])
        if !rest.isEmpty, let index = tabs.firstIndex(where: { Set($0.tree.paneIDs) == rest }) {
            tabs[index].tree = old.tree
            tabs[index].focusedPaneID = pane.id
            selectedIndex = index
        } else {
            selectedIndex = min(index, tabs.count)
            tabs.insert(Tab(tree: .pane(pane.id), focusedPaneID: pane.id), at: selectedIndex)
        }
        sortPanes()
    }

    /// Takes out a tab with its panes, to give them to another workspace.
    func takeTab(of pane: UUID) -> (tab: Tab, panes: [Pane])? {
        guard let index = tabIndex(of: pane) else { return nil }
        let tab = tabs.remove(at: index)
        let ids = Set(tab.tree.paneIDs)
        let taken = panes.filter { ids.contains($0.id) }
        panes.removeAll { ids.contains($0.id) }
        if index < selectedIndex || selectedIndex == tabs.count { selectedIndex = max(0, selectedIndex - 1) }
        return (tab, taken)
    }

    /// Adds a tab in front of the one with a pane, or at the end.
    func insert(_ tab: Tab, panes new: [Pane], before pane: UUID?) {
        let index = pane.flatMap { tabIndex(of: $0) } ?? tabs.count
        if index <= selectedIndex, !tabs.isEmpty { selectedIndex += 1 }
        tabs.insert(tab, at: index)
        panes += new
        sortPanes()
    }

    func focus(_ id: UUID) {
        guard focusedPaneID != id, let index = tabIndex(of: id) else { return }
        tabs[index].focusedPaneID = id
        selectedIndex = index
    }

    func resize(_ splitID: UUID, to fraction: CGFloat) {
        guard let tree else { return }
        tabs[selectedIndex].tree = tree.resizing(splitID, to: fraction)
    }

    func evenOutSplits() {
        guard let tree else { return }
        tabs[selectedIndex].tree = tree.evenedOut()
    }

    func toggleZoom() {
        guard let selectedTab, selectedTab.isSplit else { return }
        tabs[selectedIndex].isZoomed.toggle()
    }

    func toggleTypingInAll() {
        guard let selectedTab, selectedTab.isSplit else { return }
        tabs[selectedIndex].typesInAll.toggle()
    }

    /// The other panes that get what is typed into one.
    func typingPartners(of pane: UUID) -> [Pane] {
        guard let index = tabIndex(of: pane), tabs[index].typesInAll else { return [] }
        return tabs[index].tree.paneIDs.filter { $0 != pane }.compactMap { self.pane($0) }
    }

    private func tabIndex(of pane: UUID) -> Int? {
        tabs.firstIndex { $0.tree.paneIDs.contains(pane) }
    }

    private func sortPanes() {
        let order = tabs.flatMap(\.tree.paneIDs)
        panes.sort { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
    }
}
