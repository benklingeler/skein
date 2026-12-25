import Foundation
import Observation

/// The two workspaces, which one is open, and the panes in them.
@Observable
final class WorkspaceStore {
    typealias SessionFactory = (_ pane: UUID, _ directory: String) -> TerminalSession

    let workspaces: [Workspace]
    private(set) var active: Workspace
    /// Whether the window is in front, so that a finished pane counts as seen.
    @ObservationIgnored var isWindowActive = true {
        didSet { if isWindowActive { active.focusedPane?.markSeen() } }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeSession: SessionFactory

    init(defaults: UserDefaults = .standard, makeSession: @escaping SessionFactory) {
        self.defaults = defaults
        self.makeSession = makeSession
        workspaces = Self.load(from: defaults).map { Workspace(name: $0.name, folder: $0.folder) }
        active = workspaces[0]
    }

    // MARK: - Workspaces

    func open(_ workspace: Workspace) {
        if active !== workspace { active = workspace }
        if workspace.tree == nil { addPane(splitting: .sideBySide) }
        workspace.focusedPane?.markSeen()
    }

    func rename(_ workspace: Workspace, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        workspace.name = name
        save()
    }

    func setFolder(_ folder: String, for workspace: Workspace) {
        workspace.folder = folder
        save()
    }

    // MARK: - Panes

    func addPane(splitting axis: SplitTree.Axis) {
        let workspace = active
        let directory = workspace.focusedPane?.directory ?? workspace.folder
        let id = UUID()
        let session = makeSession(id, directory)
        let pane = Pane(id: id, directory: directory, session: session)
        session.onTitleChange = { [weak pane] in pane?.titleChanged(to: $0) }
        session.onDirectoryChange = { [weak pane] in pane?.directoryChanged(to: $0) }
        session.onCommandFinish = { [weak pane] in pane?.commandFinished() }
        session.onFocus = { [weak self, weak workspace] in
            guard let self, let workspace else { return }
            focus(id, in: workspace)
        }
        session.onExit = { [weak workspace] in workspace?.remove(id) }
        workspace.add(pane, splitting: axis)
    }

    func focus(_ pane: UUID, in workspace: Workspace) {
        workspace.focus(pane)
        open(workspace)
    }

    func received(_ event: HookEvent, for paneID: UUID) {
        guard let workspace = workspaces.first(where: { $0.pane(paneID) != nil }),
              let pane = workspace.pane(paneID)
        else { return }
        let isWatched = isWindowActive && workspace === active && workspace.focusedPaneID == paneID
        pane.received(event, isWatched: isWatched)
    }

    // MARK: - Persistence

    private struct Saved: Codable {
        let name: String
        let folder: String
    }

    private static let key = "workspaces"

    private static func load(from defaults: UserDefaults) -> [Saved] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([Saved].self, from: data), !saved.isEmpty {
            return saved
        }
        return [Saved(name: "Workspace 1", folder: home), Saved(name: "Workspace 2", folder: home)]
    }

    private func save() {
        let saved = workspaces.map { Saved(name: $0.name, folder: $0.folder) }
        defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key)
    }
}
