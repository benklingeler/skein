import AppKit
import Observation
import SkeinLink

/// The workspaces, which one is open, and the panes in them. Keeps them in a file for the next start.
@Observable
final class WorkspaceStore {
    typealias SessionFactory = (_ pane: UUID, _ directory: String, _ start: StartCommand?) -> TerminalSession

    private(set) var workspaces: [Workspace] = []
    private(set) var active: Workspace
    /// Whether the window is in front, so that a finished pane counts as seen.
    @ObservationIgnored var isWindowActive = true {
        didSet { if isWindowActive { active.focusedPane?.markSeen() } }
    }

    @ObservationIgnored var onNotification: ((Pane, _ title: String, _ text: String) -> Void)?
    /// A program asks for a notice with the sk command.
    @ObservationIgnored var onNotify: ((Pane, _ text: String) -> Void)?
    @ObservationIgnored var onBell: (() -> Void)?
    /// A command ended at the prompt of a pane.
    @ObservationIgnored var onCommandEnd: ((Pane, CommandRecord) -> Void)?
    /// The menu for a click with the right button into the focused terminal.
    @ObservationIgnored var makeTerminalMenu: (() -> NSMenu)?
    /// What became of a workspace file that could not be read at the start.
    @ObservationIgnored private(set) var damage: Damage?

    enum Damage: Equatable {
        /// The old file has a new name and new workspaces are saved.
        case movedAside(URL)
        /// The old file could not be renamed, so nothing is saved over it.
        case notSaving
    }

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let makeSession: SessionFactory
    @ObservationIgnored private var isSaving = true
    @ObservationIgnored private var lastSaved: Data?

    /// What the terminals share about commands.
    @ObservationIgnored let services: ShellServices

    init(file: URL, services: ShellServices = ShellServices(), makeSession: @escaping SessionFactory) {
        self.file = file
        self.services = services
        self.makeSession = makeSession
        let saved: Saved
        do {
            saved = try Self.load(from: file)
        } catch {
            NSLog("The workspaces could not be read: %@", "\(error)")
            saved = .initial
            damage = Self.moveAside(file)
            isSaving = damage != .notSaving
        }
        active = Workspace(name: "", folder: "")
        workspaces = saved.workspaces.map(restore)
        active = workspaces[workspaces.indices.contains(saved.activeIndex) ? saved.activeIndex : 0]
        saveOnChange()
    }

    /// Every pane in the order of the sidebar.
    var panes: [Pane] { workspaces.flatMap(\.panes) }

    // MARK: - Workspaces

    func open(_ workspace: Workspace) {
        if active !== workspace { active = workspace }
        if workspace.tabs.isEmpty { addTab() }
        workspace.focusedPane?.markSeen()
    }

    /// Folds or unfolds the open workspace. Opens any other one and shows its terminals.
    func openOrFold(_ workspace: Workspace) {
        if active === workspace, !workspace.tabs.isEmpty {
            workspace.isFolded.toggle()
        } else {
            workspace.isFolded = false
            open(workspace)
        }
    }

    /// Opens a workspace with a new terminal in its folder.
    func addTab(to workspace: Workspace) {
        workspace.isFolded = false
        active = workspace
        addTab(in: workspace.folder)
    }

    /// Opens a new workspace for a folder and names it after the project in it, unless there is a name.
    func addWorkspace(folder: String? = nil, name: String? = nil) {
        let workspace = Workspace(name: name ?? "", hasOwnName: name != nil, folder: folder ?? currentDirectory)
        workspaces.append(workspace)
        if name == nil { takeProposedName(workspace) }
        open(workspace)
    }

    /// Gives a name that the user did not choose the one that fits the new folder.
    /// A name of their own stays, and the new one is only offered.
    func changeFolder(of workspace: Workspace, to folder: String) async {
        guard folder != workspace.folder else { return }
        workspace.folder = folder
        guard workspace.hasOwnName else { return takeProposedName(workspace) }
        await workspace.nameSearch?.value
        let name = proposedName(for: workspace)
        if workspace.folder == folder, name != workspace.name { workspace.offeredName = name }
    }

    /// The best name for the folder that no other workspace has.
    func proposedName(for workspace: Workspace) -> String {
        let others = workspaces.filter { $0 !== workspace }
        let taken = Set(others.map { $0.name.lowercased() })
        // Two folders of one project, such as worktrees, are told apart by the folder, the same folder only by a number.
        let isSecond = others.contains { $0.folder == workspace.folder }
        let names = isSecond ? Array(workspace.proposedNames.prefix(1)) : workspace.proposedNames
        if let free = names.first(where: { !taken.contains($0.lowercased()) }) { return free }
        guard let name = names.first else { return workspace.name }
        var number = 2
        while taken.contains("\(name) \(number)".lowercased()) { number += 1 }
        return "\(name) \(number)"
    }

    private func takeProposedName(_ workspace: Workspace) {
        workspace.name = proposedName(for: workspace)
        Task {
            await workspace.nameSearch?.value
            if !workspace.hasOwnName { workspace.name = proposedName(for: workspace) }
        }
    }

    /// Ends all terminals of a workspace. One workspace always stays.
    func close(_ workspace: Workspace) {
        guard workspaces.count > 1, let index = workspaces.firstIndex(where: { $0 === workspace }) else { return }
        workspaces.remove(at: index)
        if active === workspace { open(workspaces[min(index, workspaces.count - 1)]) }
    }

    /// Without a name, the workspace is called after its folder again.
    func rename(_ workspace: Workspace, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != workspace.name else { return }
        workspace.hasOwnName = !name.isEmpty
        if name.isEmpty { takeProposedName(workspace) } else { workspace.name = name }
    }

    // MARK: - Panes

    func addTab(in directory: String? = nil, running start: StartCommand? = nil) {
        active.addTab(with: newPane(in: directory, running: start))
    }

    func split(_ axis: SplitTree.Axis) {
        active.split(axis, adding: newPane())
    }

    func focus(_ pane: Pane) {
        guard let workspace = workspace(of: pane.id) else { return }
        workspace.focus(pane.id)
        open(workspace)
    }

    /// Moves through all panes in the order of the sidebar and starts over at the end.
    func focusPane(offset: Int) {
        let panes = panes
        guard let current = panes.firstIndex(where: { $0.id == active.focusedPaneID }) else { return }
        focus(panes[(current + offset + panes.count) % panes.count])
    }

    /// The next pane after the focused one, in the order of the sidebar, where Claude waits or has news.
    var nextWaitingPane: Pane? {
        let panes = panes
        let current = panes.firstIndex { $0.id == active.focusedPaneID }
        let start = current.map { $0 + 1 } ?? 0
        return (panes[start...] + panes[..<(current ?? 0)]).first { $0.agent?.needsAttention == true }
    }

    /// Opens a file that a program in a pane named, for example "src/main.swift:12".
    func openFile(_ text: String, from pane: Pane) {
        guard let reference = FileReference(text, in: pane.directory) else { return }
        focus(pane)
        openFile(reference)
    }

    func openFile(_ reference: FileReference) {
        if !reference.openInDefaultApp() { addTab(running: .edit(reference)) }
    }

    /// Opens what the sk command asks for.
    func open(_ request: OpenRequest) {
        if request.inNewWorkspace {
            addWorkspace(folder: request.path, name: request.workspaceName)
        } else if request.isFolder {
            addTab(in: request.path)
        } else {
            openFile(FileReference(path: request.path, line: request.line))
        }
    }

    func received(_ event: HookEvent, for paneID: UUID) {
        guard let pane = workspace(of: paneID)?.pane(paneID) else { return }
        pane.received(event, isWatched: isWatched(pane))
    }

    func received(_ message: PaneMessage, for paneID: UUID) {
        guard let pane = workspace(of: paneID)?.pane(paneID) else { return }
        switch message {
        case let .status(text): pane.noteChanged(to: text)
        case let .notify(text): onNotify?(pane, text)
        }
    }

    func received(_ message: ShellMessage, for paneID: UUID) {
        guard let pane = workspace(of: paneID)?.pane(paneID) else { return }
        pane.shell.received(message)
        if case let .finished(record) = message { onCommandEnd?(pane, record) }
    }

    /// Whether the user has the pane in front of them.
    func isWatched(_ pane: Pane) -> Bool { isWindowActive && active.focusedPaneID == pane.id }

    private func workspace(of pane: UUID) -> Workspace? {
        workspaces.first { $0.pane(pane) != nil }
    }

    private var currentDirectory: String { active.focusedPane?.directory ?? active.folder }

    private func newPane(in directory: String? = nil, running start: StartCommand? = nil) -> Pane {
        let id = UUID()
        let directory = directory ?? currentDirectory
        let pane = Pane(
            id: id, directory: directory, session: makeSession(id, directory, start), services: services
        )
        connect(pane)
        return pane
    }

    private func connect(_ pane: Pane) {
        let session = pane.session
        session.onStart = { [weak pane] in pane?.started() }
        session.onTitleChange = { [weak pane] in pane?.titleChanged(to: $0) }
        session.onDirectoryChange = { [weak pane] in pane?.directoryChanged(to: $0) }
        session.onCommandFinish = { [weak pane] in pane?.commandFinished() }
        session.onFocus = { [weak self, weak pane] in
            if let pane { self?.focus(pane) }
        }
        session.onOpenFile = { [weak self, weak pane] in
            if let pane { self?.openFile($0, from: pane) }
        }
        session.onNotification = { [weak self, weak pane] title, text in
            if let pane { self?.onNotification?(pane, title, text) }
        }
        session.onBell = { [weak self] in self?.onBell?() }
        session.onKey = { [weak self, weak pane] event in
            guard let self, let pane else { return false }
            for partner in partners(of: pane) where !partner.shell.handle(event) { partner.session.receive(event) }
            return pane.shell.handle(event)
        }
        session.onPaste = { [weak self, weak pane] in
            guard let self, let pane else { return false }
            partners(of: pane).forEach { $0.session.pasteFromClipboard() }
            return false
        }
        session.makeMenu = { [weak self] in self?.makeTerminalMenu?() ?? NSMenu() }
        session.onExit = { [weak self, id = pane.id] in self?.workspace(of: id)?.remove(id) }
    }

    private func partners(of pane: Pane) -> [Pane] {
        workspace(of: pane.id)?.typingPartners(of: pane.id) ?? []
    }

    // MARK: - Saving

    private struct Saved: Codable {
        struct Entry: Codable {
            var name: String
            /// Missing in files from before names followed the folder.
            var hasOwnName: Bool?
            var folder: String
            /// Missing in files from before workspaces could fold.
            var isFolded: Bool?
            var tabs: [Workspace.Tab] = []
            var selectedIndex = 0
            var panes: [Pane.Saved] = []

            /// Before, a workspace was called "Workspace 1", "Home" or exactly like its folder until the user renamed it.
            var isNamedByUser: Bool {
                hasOwnName ?? (name.wholeMatch(of: /Workspace \d+|Home/) == nil
                    && name.lowercased() != (folder as NSString).lastPathComponent.lowercased())
            }
        }

        var workspaces: [Entry]
        var activeIndex = 0

        static var initial: Saved {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return Saved(workspaces: [
                .init(name: "Workspace 1", folder: home), .init(name: "Workspace 2", folder: home),
            ])
        }
    }

    /// Saves a last time. The Claude sessions end after this and must not disappear from the file.
    func saveForQuit() {
        save()
        isSaving = false
    }

    private func saveOnChange() {
        withObservationTracking {
            save()
        } onChange: { [weak self] in
            Task { @MainActor in self?.saveOnChange() }
        }
    }

    private func save() {
        let saved = Saved(
            workspaces: workspaces.map {
                .init(
                    name: $0.name, hasOwnName: $0.hasOwnName, folder: $0.folder, isFolded: $0.isFolded, tabs: $0.tabs,
                    selectedIndex: $0.selectedIndex, panes: $0.panes.map(\.saved)
                )
            },
            activeIndex: workspaces.firstIndex { $0 === active } ?? 0
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard isSaving, let data = try? encoder.encode(saved), data != lastSaved else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            lastSaved = data
        } catch {
            NSLog("The workspaces could not be saved: %@", error.localizedDescription)
        }
    }

    private static func load(from file: URL) throws -> Saved {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return .initial
        }
        let saved = try JSONDecoder().decode(Saved.self, from: data)
        return saved.workspaces.isEmpty ? .initial : saved
    }

    private static func moveAside(_ file: URL) -> Damage {
        let date = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: .current
        ))
        let copy = file.deletingLastPathComponent().appending(path: "workspaces unreadable \(date).json")
        do {
            try FileManager.default.moveItem(at: file, to: copy)
            return .movedAside(copy)
        } catch {
            NSLog("The unreadable workspaces could not be moved aside: %@", error.localizedDescription)
            return .notSaving
        }
    }

    private func restore(_ entry: Saved.Entry) -> Workspace {
        let panes = entry.panes.map { saved in
            let start = saved.session.map { StartCommand.resume($0) }
            let pane = Pane(saved, session: makeSession(saved.id, saved.directory, start), services: services)
            connect(pane)
            return pane
        }
        let known = Set(panes.map(\.id))
        return Workspace(
            name: entry.name, hasOwnName: entry.isNamedByUser, folder: entry.folder, isFolded: entry.isFolded ?? false,
            tabs: entry.tabs.filter { known.isSuperset(of: $0.tree.paneIDs) },
            selectedIndex: entry.selectedIndex, panes: panes
        )
    }
}
