import Foundation
import Observation

/// A named folder with its panes.
@Observable
final class Workspace: Identifiable {
    let id = UUID()
    var name: String
    var folder: String
    private(set) var tree: SplitTree?
    private(set) var panes: [Pane] = []
    private(set) var focusedPaneID: UUID?

    init(name: String, folder: String) {
        self.name = name
        self.folder = folder
    }

    var focusedPane: Pane? { pane(focusedPaneID) }

    func pane(_ id: UUID?) -> Pane? {
        panes.first { $0.id == id }
    }

    func add(_ pane: Pane, splitting axis: SplitTree.Axis) {
        if let tree, let target = focusedPaneID {
            self.tree = tree.splitting(target, along: axis, adding: pane.id)
        } else {
            tree = .pane(pane.id)
        }
        panes.append(pane)
        sortPanes()
        focusedPaneID = pane.id
    }

    /// Removes a pane and focuses the one that takes its place.
    func remove(_ id: UUID) {
        guard let index = panes.firstIndex(where: { $0.id == id }) else { return }
        tree = tree?.removing(id)
        panes.remove(at: index)
        if focusedPaneID == id {
            focusedPaneID = panes.isEmpty ? nil : panes[min(index, panes.count - 1)].id
        }
    }

    func focus(_ id: UUID) {
        guard focusedPaneID != id, pane(id) != nil else { return }
        focusedPaneID = id
    }

    func resize(_ splitID: UUID, to fraction: CGFloat) {
        tree = tree?.resizing(splitID, to: fraction)
    }

    private func sortPanes() {
        let order = tree?.paneIDs ?? []
        panes.sort { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
    }
}
