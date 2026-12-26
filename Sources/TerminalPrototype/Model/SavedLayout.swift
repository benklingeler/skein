import Foundation
import Observation

/// A workspace to open again and again: its folder, tabs and splits, and what each terminal starts with.
struct SavedLayout: Codable, Equatable, Identifiable {
    struct Terminal: Codable, Equatable, Identifiable {
        var id: UUID
        var folder: String
        /// Chosen by the user.
        var name: String?
        /// Empty for a terminal that only waits at its prompt.
        var command = ""
    }

    var id = UUID()
    var name: String
    var folder: String
    var tabs: [Workspace.Tab]
    var selectedIndex: Int
    var terminals: [Terminal]
}

extension SavedLayout {
    /// The workspace as it is now, with the commands that run in it.
    init(_ workspace: Workspace) {
        name = workspace.name
        folder = workspace.folder
        tabs = workspace.tabs.map { Workspace.Tab(tree: $0.tree, focusedPaneID: $0.focusedPaneID) }
        selectedIndex = workspace.selectedIndex
        terminals = workspace.panes.map {
            Terminal(id: $0.id, folder: $0.directory, name: $0.name, command: Self.command(of: $0))
        }
    }

    private static func command(of pane: Pane) -> String {
        let command = pane.shell.running?.command ?? ""
        // The next one starts a session of its own and does not go on with this one.
        guard let session = pane.resumable else { return command }
        let continues = command.isEmpty || command.lowercased().contains(session.id.uuidString.lowercased())
        return continues ? session.agent.rawValue : command
    }

    /// Two workspaces can come from one layout, so each gets terminals of its own.
    func withNewTerminals() -> SavedLayout {
        let ids = Dictionary(terminals.map { ($0.id, UUID()) }) { first, _ in first }
        var copy = self
        copy.terminals = terminals.map { terminal in
            var terminal = terminal
            terminal.id = ids[terminal.id] ?? terminal.id
            return terminal
        }
        copy.tabs = tabs.filter { $0.tree.paneIDs.allSatisfy { ids[$0] != nil } }.map { tab in
            Workspace.Tab(tree: tab.tree.renaming(ids), focusedPaneID: ids[tab.focusedPaneID] ?? tab.focusedPaneID)
        }
        return copy
    }

    /// Such as "3 terminals in ~/Code/shop".
    var summary: String {
        "\(terminals.count) \(terminals.count == 1 ? "terminal" : "terminals") in \(folder.abbreviatingHome)"
    }
}

private extension SplitTree {
    func renaming(_ ids: [UUID: UUID]) -> SplitTree {
        switch self {
        case let .pane(id): .pane(ids[id] ?? id)
        case let .split(split): .split(Split(
            id: UUID(), axis: split.axis, fraction: split.fraction,
            first: split.first.renaming(ids), second: split.second.renaming(ids)
        ))
        }
    }
}

/// The layouts in the order in which the user added them.
@Observable
final class LayoutStore {
    private(set) var layouts: [SavedLayout] = []
    /// What the settings window is asked to edit, a new one or one from the list.
    var draft: SavedLayout?

    @ObservationIgnored private let file: URL?

    init(file: URL? = nil) {
        self.file = file
        layouts = file.flatMap { SavedFile.read([SavedLayout].self, from: $0) } ?? []
    }

    /// Adds a layout, or puts it in place of the one with the same id. Without a name, it is called like its folder.
    func save(_ layout: SavedLayout) {
        var layout = layout
        layout.name = layout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if layout.name.isEmpty { layout.name = layout.folder.folderName }
        for index in layout.terminals.indices {
            layout.terminals[index].command = layout.terminals[index].command.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
            layouts[index] = layout
        } else {
            layouts.append(layout)
        }
        write()
    }

    func remove(_ id: SavedLayout.ID) {
        layouts.removeAll { $0.id == id }
        write()
    }

    private func write() {
        guard let file else { return }
        SavedFile.write(layouts, to: file)
    }
}
