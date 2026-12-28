import AppKit
import Observation
import SkeinLink

/// The workspaces of a window, which one is open, and the panes in them. Keeps them in a file for the next start.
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
    /// Brings the window in front of the others.
    @ObservationIgnored var bringForward: (() -> Void)?
    /// What the other windows of the app show.
    @ObservationIgnored var otherWindows: (() -> [WorkspaceStore])?
    /// Gives a workspace to another window, or to a new one.
    @ObservationIgnored var moveToWindow: ((Workspace, WorkspaceStore?) -> Void)?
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
    @ObservationIgnored private var hasQuit = false
    @ObservationIgnored private var lastSaved: Data?

    /// What the terminals share about commands.
    @ObservationIgnored let services: ShellServices

    /// Starts with what the file holds, or with one workspace that may come from another window.
    init(
        file: URL, services: ShellServices = ShellServices(), first: Workspace? = nil,
        makeSession: @escaping SessionFactory
    ) {
        self.file = file
        self.services = services
        self.makeSession = makeSession
        if let first {
            active = first
            workspaces = [first]
            first.panes.forEach(connect)
            if first.name.isEmpty { takeProposedName(first) }
            saveOnChange()
            return
        }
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

    /// Opens a new workspace without a project, in the home folder like the one of a first start.
    func addBlankWorkspace() {
        addWorkspace(folder: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    /// Opens a new workspace like a layout and starts its commands.
    func open(_ layout: SavedLayout) {
        let layout = layout.withNewTerminals()
        func existing(_ folder: String) -> String? { OpenRequest(path: folder).isFolder ? folder : nil }
        let folder = existing(layout.folder) ?? FileManager.default.homeDirectoryForCurrentUser.path
        let panes = layout.terminals.map { terminal in
            let pane = newPane(
                terminal.id, in: existing(terminal.folder) ?? folder,
                running: terminal.command.isEmpty ? nil : .command(terminal.command)
            )
            pane.rename(to: terminal.name ?? "")
            pane.startsHidden = !terminal.command.isEmpty
            return pane
        }
        let workspace = Workspace(
            name: layout.name, folder: folder, tabs: layout.tabs, selectedIndex: layout.selectedIndex, panes: panes
        )
        workspaces.append(workspace)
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
        closed.add(place(of: workspace, at: index))
        release(workspace)
        workspace.panes.forEach { $0.session.end() }
    }

    /// Takes a workspace out for another window, without ending its terminals. Without its last one, the window has
    /// to close.
    func release(_ workspace: Workspace) {
        guard let index = workspaces.firstIndex(where: { $0 === workspace }) else { return }
        guard workspaces.count > 1 else { return empty() }
        workspaces.remove(at: index)
        if active === workspace { open(workspaces[min(index, workspaces.count - 1)]) }
    }

    /// Takes a workspace from another window, with its running terminals.
    func take(_ workspace: Workspace) {
        workspaces.append(workspace)
        workspace.panes.forEach(connect)
        if !workspace.hasOwnName { takeProposedName(workspace) }
        open(workspace)
    }

    /// Ends all terminals and forgets the file, because the window closes. Another window can open them again.
    func end() -> [ClosedPlaces.Place] {
        let places = workspaces.enumerated().map { place(of: $1, at: $0) }
        let panes = panes
        empty()
        panes.forEach { $0.session.end() }
        try? FileManager.default.removeItem(at: file)
        return places
    }

    private func empty() {
        (isSaving, hasQuit) = (false, true)
        workspaces = []
        active = Workspace(name: "", folder: "")
    }

    /// Lets "Reopen" bring back what another window had.
    func remember(_ places: [ClosedPlaces.Place]) {
        places.forEach { closed.add($0) }
    }

    private func place(of workspace: Workspace, at index: Int) -> ClosedPlaces.Place {
        let outputs = workspace.panes.compactMap { pane in output(of: pane).map { (pane.id, $0) } }
        return .workspace(.init(entry: Saved.Entry(workspace), outputs: Dictionary(outputs) { $1 }, index: index))
    }

    /// Without a name, the workspace is called after its folder again.
    func rename(_ workspace: Workspace, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != workspace.name else { return }
        workspace.hasOwnName = !name.isEmpty
        if name.isEmpty { takeProposedName(workspace) } else { workspace.name = name }
    }

    /// Moves a workspace in front of another one, or to the end.
    func move(_ workspace: Workspace, before other: Workspace?) {
        guard workspace !== other, let index = workspaces.firstIndex(where: { $0 === workspace }) else { return }
        var workspaces = workspaces
        workspaces.remove(at: index)
        workspaces.insert(workspace, at: workspaces.firstIndex { $0 === other } ?? workspaces.count)
        if workspaces.map(\.id) != self.workspaces.map(\.id) { self.workspaces = workspaces }
    }

    // MARK: - Tabs

    /// Moves the tab of a pane in front of the tab of another one, or to the end of a workspace.
    func moveTab(of pane: UUID, to target: Workspace, before other: UUID?) {
        guard let source = workspace(of: pane), let (index, tab) = source.tab(of: pane) else { return }
        if let other, tab.tree.paneIDs.contains(other) { return }
        if source === target {
            let next = source.tabs.indices.contains(index + 1) ? source.tabs[index + 1].tree.paneIDs.first : nil
            let place = other.flatMap { target.tab(of: $0)?.tab.tree.paneIDs.first }
            if next == place { return }
        }
        let focused = active.focusedPaneID
        guard let taken = source.takeTab(of: pane) else { return }
        target.insert(taken.tab, panes: taken.panes, before: other)
        // The user goes on with the terminal they had.
        if let focused, let workspace = workspace(of: focused) {
            workspace.focus(focused)
            if active !== workspace { active = workspace }
        }
    }

    /// Where the open tab goes with one step, over the edge into the next workspace.
    private func step(_ offset: Int) -> (target: Workspace, before: UUID?)? {
        guard let pane = active.focusedPaneID, let index = active.tab(of: pane)?.index,
              let place = workspaces.firstIndex(where: { $0 === active })
        else { return nil }
        let tabs = active.tabs
        if offset < 0 {
            if index > 0 { return (active, tabs[index - 1].tree.paneIDs.first) }
            return place > 0 ? (workspaces[place - 1], nil) : nil
        }
        if index + 1 < tabs.count {
            return (active, index + 2 < tabs.count ? tabs[index + 2].tree.paneIDs.first : nil)
        }
        guard place + 1 < workspaces.count else { return nil }
        return (workspaces[place + 1], workspaces[place + 1].tabs.first?.tree.paneIDs.first)
    }

    func canMoveTab(_ offset: Int) -> Bool { step(offset) != nil }

    func moveTab(_ offset: Int) {
        guard let pane = active.focusedPaneID, let step = step(offset) else { return }
        step.target.isFolded = false
        moveTab(of: pane, to: step.target, before: step.before)
    }

    // MARK: - Closing and opening again

    /// What "Reopen" would bring back.
    private(set) var closed = ClosedPlaces()

    /// Ends a terminal and remembers it.
    func remove(_ id: UUID) {
        guard let workspace = workspace(of: id), let pane = workspace.pane(id), let (index, tab) = workspace.tab(of: id)
        else { return }
        if !hasQuit {
            closed.add(.pane(.init(
                pane: pane.saved, output: output(of: pane), workspace: workspace.id, tab: tab, index: index
            )))
        }
        workspace.remove(id)
        pane.session.end()
    }

    func reopen() {
        switch closed.takeLast() {
        case let .pane(place):
            if let output = place.output { services.output?.save(output, for: place.pane.id) }
            let workspace = workspaces.first { $0.id == place.workspace } ?? active
            workspace.isFolded = false
            workspace.putBack(restore(place.pane), tab: place.tab, at: place.index)
            open(workspace)
        case let .workspace(place):
            for (pane, output) in place.outputs { services.output?.save(output, for: pane) }
            let workspace = restore(place.entry)
            workspaces.insert(workspace, at: min(place.index, workspaces.count))
            open(workspace)
        case nil: break
        }
    }

    private func output(of pane: Pane) -> String? {
        services.settings.restoresOutput ? pane.savableOutput : nil
    }

    private func saveOutput(besides others: [Pane]) {
        guard let saved = services.output else { return }
        guard services.settings.restoresOutput else { return saved.keepOnly([]) }
        // One that did not start since the last restart still has its file.
        for pane in panes where pane.hasStarted { saved.save(output(of: pane) ?? "", for: pane.id) }
        saved.keepOnly((panes + others).map(\.id))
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

    /// Opens a pane and brings its window to the front.
    func show(_ pane: Pane) {
        focus(pane)
        bringForward?()
    }

    /// The next pane after the focused one, in the order of the sidebar, where Claude waits or has news. After the
    /// last one of this window come those of the others.
    func nextWaiting(besides others: [WorkspaceStore] = []) -> (store: WorkspaceStore, pane: Pane)? {
        let current = panes.firstIndex { $0.id == active.focusedPaneID }
        let own = panes.map { (store: self, pane: $0) }
        let foreign = others.flatMap { store in store.panes.map { (store: store, pane: $0) } }
        return (own[(current.map { $0 + 1 } ?? 0)...] + foreign + own[..<(current ?? 0)])
            .first { $0.pane.status?.needsAttention == true }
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

    /// Opens what another app hands over: a folder, a file or an ssh link. False if it cannot.
    func open(_ url: URL) -> Bool {
        guard url.isFileURL else {
            guard let address = SSHAddress(url) else { return false }
            addTab(running: .connect(address))
            return true
        }
        // Without the slash at the end of a folder.
        let path = url.path
        if OpenRequest(path: path).isFolder {
            addTab(in: path)
        } else if ["command", "tool"].contains(url.pathExtension.lowercased()) {
            addTab(in: FileManager.default.homeDirectoryForCurrentUser.path, running: .run(path: path))
        } else {
            // Not in its usual app, which may be the one that handed it over.
            addTab(running: .edit(FileReference(path: path)))
        }
        return true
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

    /// Returns the answer to the shell.
    @discardableResult
    func received(_ message: ShellMessage, for paneID: UUID) -> String {
        guard let pane = workspace(of: paneID)?.pane(paneID) else { return "" }
        let answer = pane.shell.received(message)
        if case let .finished(record) = message { onCommandEnd?(pane, record) }
        return answer
    }

    /// Whether the user has the pane in front of them.
    func isWatched(_ pane: Pane) -> Bool { isWindowActive && active.focusedPaneID == pane.id }

    private func workspace(of pane: UUID) -> Workspace? {
        workspaces.first { $0.pane(pane) != nil }
    }

    private var currentDirectory: String { active.focusedPane?.directory ?? active.folder }

    private func newPane(
        _ id: UUID = UUID(), in directory: String? = nil, running start: StartCommand? = nil
    ) -> Pane {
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
            for partner in partners(of: pane) {
                partner.shell.changesWithoutKey()
                partner.session.pasteFromClipboard()
            }
            pane.shell.changesWithoutKey()
            return false
        }
        session.onClick = { [weak pane] in pane?.shell.changesWithoutKey() }
        session.makeMenu = { [weak self] in self?.makeTerminalMenu?() ?? NSMenu() }
        session.onExit = { [weak self, id = pane.id] in self?.remove(id) }
    }

    private func partners(of pane: Pane) -> [Pane] {
        workspace(of: pane.id)?.typingPartners(of: pane.id) ?? []
    }

    // MARK: - Saving

    struct Saved: Codable {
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

            init(name: String, folder: String) {
                self.name = name
                self.folder = folder
            }

            init(_ workspace: Workspace) {
                name = workspace.name
                hasOwnName = workspace.hasOwnName
                folder = workspace.folder
                isFolded = workspace.isFolded
                tabs = workspace.tabs
                selectedIndex = workspace.selectedIndex
                panes = workspace.panes.map(\.saved)
            }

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
            return Saved(workspaces: [.init(name: "Home", folder: home)])
        }
    }

    /// Saves a last time. The Claude sessions end after this and must not disappear from the file.
    /// The output of the panes in other windows stays too.
    func saveForQuit(besides others: [Pane] = []) {
        save()
        saveOutput(besides: others)
        isSaving = false
        hasQuit = true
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
            workspaces: workspaces.map(Saved.Entry.init),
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

    private func restore(_ saved: Pane.Saved) -> Pane {
        let start = saved.session.map { StartCommand.resume($0) }
        let pane = Pane(saved, session: makeSession(saved.id, saved.directory, start), services: services)
        connect(pane)
        return pane
    }

    private func restore(_ entry: Saved.Entry) -> Workspace {
        let panes = entry.panes.map(restore)
        let known = Set(panes.map(\.id))
        return Workspace(
            name: entry.name, hasOwnName: entry.isNamedByUser, folder: entry.folder, isFolded: entry.isFolded ?? false,
            tabs: entry.tabs.filter { known.isSuperset(of: $0.tree.paneIDs) },
            selectedIndex: entry.selectedIndex, panes: panes
        )
    }
}
