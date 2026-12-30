import AppKit
import SkeinLink

/// What the Git menu and the bar do with the repository of the terminal that has the keyboard.
extension MainWindowController {
    private var git: GitService { store.services.git }
    private var repository: GitRepository? { gitFocus.repository }
    private var showsBar: Bool { store.services.settings.showsStatusBar }

    static func barActions(_ controller: @escaping () -> MainWindowController?) -> GitBar.Actions {
        GitBar.Actions(
            open: { controller()?.openGitPanel($0) },
            sync: { controller()?.syncRepository(nil) },
            openRequest: { controller()?.openRequest(nil) },
            menu: { controller().map { $0.menu(of: $0.repository) } ?? NSMenu() },
            openRepositories: { controller()?.showRepositories(nil) },
            createRepository: { controller()?.createRepository(nil) },
            installGit: { controller()?.installGit() }
        )
    }

    func connectGit() {
        gitFocus.onMove = { [weak self] in self?.gitPanel.close() }
        gitPanel.onChange = { [weak self] in
            guard let self else { return }
            gitFocus.isPanelOpen = gitPanel.panel != nil
        }
    }

    // MARK: - Panel

    @objc func showChanges(_: Any?) { openGitPanel(.changes) }
    @objc func switchBranch(_: Any?) { openGitPanel(.branches) }
    @objc func showHistory(_: Any?) { openGitPanel(.history) }

    func openGitPanel(_ page: GitPanelModel.Page) {
        guard let window, let repository else { return }
        gitPanel.toggle(page, of: repository, over: window, isAboveBar: showsBar, actions: panelActions)
    }

    /// Asks for the name of a branch that takes the commits of this one along, or the ones that are on no branch.
    func nameNewBranch(in repository: GitRepository) {
        guard let window else { return }
        if gitPanel.model?.repository !== repository {
            gitPanel.show(.branches, of: repository, over: window, isAboveBar: showsBar, actions: panelActions)
        }
        gitPanel.model?.page = .branches
        gitPanel.model?.naming = repository.isRead && repository.status.branch == nil
            ? .branch(start: nil, title: "New branch for the commits at “\(repository.state.headName)”") : .commits
    }

    private var panelActions: GitPanelActions {
        GitPanelActions(
            open: { [weak self] in self?.open($0) },
            openFolder: { [weak self] in self?.goTo(folder: $0) },
            ask: { [weak self] in self?.ask($0) },
            menu: { [weak self] in self.map { $0.menu(of: $0.gitPanel.model?.repository) } ?? NSMenu() },
            sync: { [weak self] in
                guard let self, let shown = gitPanel.model?.repository else { return }
                shown.takeStep(publish: { publish(shown, over: window) }, ask: ask)
            }
        )
    }

    private func ask(_ question: Question) {
        if let window = gitPanel.panel ?? window { question.ask(in: window) }
    }

    /// A file with a conflict opens where the conflict is.
    private func open(_ change: GitChange) {
        guard let repository = gitPanel.model?.repository else { return }
        store.openFile(FileReference(
            path: repository.folder.root + "/" + change.path,
            line: change.isConflict ? repository.firstMark(in: change) : nil
        ))
    }

    /// Goes to a terminal in the folder, or opens one.
    private func goTo(folder: String) {
        let place = folder.onDisk + "/"
        if let pane = store.panes.first(where: { ($0.directory.onDisk + "/").hasPrefix(place) }) {
            store.focus(pane)
        } else {
            store.addTab(in: folder)
        }
    }

    // MARK: - Repository

    @objc func syncRepository(_: Any?) {
        repository?.takeStep(publish: { publishRepository(nil) }, ask: ask)
    }

    @objc func fetchRepository(_: Any?) { repository?.fetch() }

    @objc func openRequest(_: Any?) {
        guard let repository else { return }
        if let page = repository.request?.page ?? repository.checks?.page {
            git.openPage(page)
        } else if repository.canAskForMerge {
            openGitPanel(.request)
        }
    }

    @objc func openOnHost(_: Any?) {
        if let page = repository?.pages?.start { git.openPage(page) }
    }

    @objc func copyWebAddress(_: Any?) {
        if let page = repository?.pages?.start { NSPasteboard.copy(page.absoluteString) }
    }

    @objc func toggleStatusBar(_: Any?) {
        gitPanel.close()
        store.services.settings.showsStatusBar.toggle()
    }

    /// macOS brings git with its developer tools, and has a window that installs them.
    func installGit() {
        Task {
            _ = try? await LocalCommand.run(
                URL(filePath: "/usr/bin/xcode-select"), ["--install"], environment: [:], timeout: .seconds(30)
            )
        }
    }

    private func menu(of repository: GitRepository?) -> NSMenu {
        let actions = repository.map { shown in
            shown.menu { [weak self] in self?.publish(shown, over: self?.window) }
        } ?? []
        return NSMenu(actions + [[
            MenuAction("All Repositories…") { [weak self] in self?.showRepositories(nil) },
            MenuAction("Accounts…") { [weak self] in self?.showAccounts(nil) },
        ]])
    }

    // MARK: - Menu

    /// Nil for items that have nothing to do with git.
    func canPerformGit(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(toggleStatusBar):
            item.title = showsBar ? "Hide Status Bar" : "Show Status Bar"
            return true
        case #selector(showChanges), #selector(switchBranch), #selector(showHistory):
            return repository != nil
        case #selector(syncRepository):
            let label = repository.flatMap { $0.isRead ? SyncLabel($0) : nil }
            item.title = label.flatMap { $0.isQuiet ? nil : $0.title } ?? "Sync"
            return label != nil && repository?.isBusy == false
        case #selector(fetchRepository):
            return repository?.state.remote != nil && repository?.isBusy == false
        case #selector(openRequest):
            let kind = repository?.pages?.kind ?? .github
            let request = repository?.request
            item.title = request.map { "Open \(kind.requestName) \(kind.requestSign)\($0.number)" } ?? "New \(kind.requestName)…"
            return request != nil || repository?.canAskForMerge == true
        case #selector(openOnHost):
            item.title = "Open on \(repository?.pages?.name ?? "GitHub or GitLab")"
            return repository?.pages != nil
        case #selector(copyWebAddress):
            return repository?.pages != nil
        case #selector(createRepository), #selector(cloneRepository), #selector(openRepository), #selector(showRepositories):
            return git.program != nil
        default:
            return nil
        }
    }
}
