import AppKit

/// What brings repositories to this Mac and to a host, and what opens them.
extension MainWindowController {
    private var git: GitService { store.services.git }

    // MARK: - Opening

    /// Goes to the workspace of a folder in any window, or makes one in this window.
    func goToWorkspace(in folder: String) {
        let place = folder.onDisk
        for store in [store] + (windows?.others(than: store) ?? []) {
            guard let workspace = store.workspaces.first(where: { $0.folder.onDisk == place }) else { continue }
            store.open(workspace)
            store.bringForward?()
            return
        }
        store.addWorkspace(folder: folder)
        store.bringForward?()
    }

    func openTab(in folder: String) {
        store.addTab(in: folder)
        store.bringForward?()
    }

    /// Searches the repositories on this Mac.
    @objc func openRepository(_: Any?) {
        guard let window else { return }
        Task { [self] in
            // Later searches show what is known, and what is new since then comes with the next one.
            if git.list.isKnown { Task { await git.list.update() } } else { await git.list.update() }
            quickSearch.show(.repositories(git.list) { [weak self] in self?.goToWorkspace(in: $0) } clone: { [weak self] in
                self?.cloneRepository(nil)
            }, over: window)
        }
    }

    // The app has one window for each of these.
    @objc func showRepositories(_: Any?) { git.onRepositories() }
    @objc func showAccounts(_: Any?) { git.onAccounts() }

    // MARK: - New

    @objc func createRepository(_: Any?) { create(over: window) }

    func create(over window: NSWindow?) {
        guard let window else { return }
        let folder = gitFocus.folder
        let repository = gitFocus.repository?.folder
        Task {
            // The first search takes seconds, and beside an open repository nothing depends on it.
            if repository == nil, !git.list.isKnown { await git.list.update() }
            let (start, folder) = RepositoryCreation.beginning(in: folder, repository: repository, service: git)
            show(RepositoryCreation(start, in: folder, service: git), over: window)
        }
    }

    @objc func publishRepository(_: Any?) {
        if let repository = gitFocus.repository { publish(repository, over: window) }
    }

    func publish(_ repository: GitRepository, over window: NSWindow?) {
        if let window { show(RepositoryCreation(publishing: repository), over: window) }
    }

    private func show(_ creation: RepositoryCreation, over window: NSWindow) {
        gitPanel.close()
        Sheet.open(over: window) { close in
            CreateRepositoryView(creation: creation, finish: { [weak self] repository in
                // Someone who made a repository out of the folder that they are in stays there.
                if creation.madeFolder { self?.goToWorkspace(in: repository.folder.root) } else { self?.gitFocus.look() }
            }, close: close)
        }
    }

    // MARK: - Clone

    @objc func cloneRepository(_: Any?) { clone(over: window) }

    func clone(over window: NSWindow?) {
        guard let window else { return }
        gitPanel.close()
        let folder = git.list.folders.first ?? FileManager.default.homeDirectoryForCurrentUser.path
        Sheet.open(over: window) { close in
            CloneRepositoryView(cloning: RepositoryClone(in: folder, service: git), finish: { [weak self] in
                self?.goToWorkspace(in: $0.root)
            }, close: close)
        }
    }
}

extension QuickSearch {
    /// The repositories on this Mac, by their name and the folders around them.
    static func repositories(
        _ list: RepositoryList, open: @escaping (String) -> Void, clone: @escaping () -> Void
    ) -> QuickSearch {
        let all = list.repositories
        let new = SearchResult(id: "clone", title: "Clone Repository…", symbol: "arrow.down.circle") { .finish(clone) }
        return QuickSearch(
            prompt: "Search repositories", hint: "Return goes to the workspace of the repository, or makes one."
        ) { text in
            SearchRank.sort(all, by: text, name: \.name, note: \.id.abbreviatingHome).map { repository in
                SearchResult(
                    id: repository.id, title: repository.name,
                    note: (repository.id as NSString).deletingLastPathComponent.abbreviatingHome,
                    mark: HostMark(kind: repository.remote.flatMap { list.service?.pages(of: $0)?.kind ?? .other })
                ) { .finish { open(repository.id) } }
            } + [new]
        }
    }
}
