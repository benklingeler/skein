import Foundation
import Observation

/// All repositories in the folders with projects.
@Observable
final class RepositoryList {
    private(set) var repositories: [LocalRepository] = []
    /// False until the first search ended.
    private(set) var isKnown = false
    private(set) var isSearching = false
    /// How many repositories are left while all of them ask their hosts.
    private(set) var waiting = 0

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored weak var service: GitService?
    @ObservationIgnored private var search: (folders: [String], task: Task<Void, Never>)?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// The folders that are searched: the ones of the settings, else the usual ones.
    var folders: [String] {
        settings.projectFolders.isEmpty ? LocalRepository.usualFolders() : settings.projectFolders.map(\.onDisk)
    }

    var places: RepositoryPlaces { RepositoryPlaces(repositories) }

    /// Looks for repositories. Someone who asks while the same folders are searched gets the result of that search.
    func update() async {
        let folders = folders
        while let search {
            await search.task.value
            if search.folders == folders { return }
        }
        let task = Task {
            isSearching = true
            let found = await LocalRepository.find(in: folders)
            if found != repositories { repositories = found }
            (isKnown, isSearching, search) = (true, false, nil)
        }
        search = (folders, task)
        await task.value
    }

    /// Reads the state of all of them.
    func readStates() async {
        await forEach(all) { await $0.refresh() }
    }

    /// Asks every host for new commits.
    func fetchAll() async {
        await askHosts { _ = await $0.fetch().value }
    }

    /// Gets the new commits where nothing can go wrong, because nothing changed on this side.
    func pullAll() async {
        await askHosts { repository in
            guard await repository.fetch().value, case .pull = repository.state.step,
                  repository.status.changes.isEmpty else { return }
            _ = await repository.bringTogether().value
        }
    }

    private var all: [GitRepository] {
        guard let service else { return [] }
        return repositories.map { service.repository($0.folder) }
    }

    private func askHosts(_ act: @escaping @MainActor (GitRepository) async -> Void) async {
        guard waiting == 0 else { return }
        let repositories = all.filter { !$0.isRead || $0.state.remote != nil }
        waiting = repositories.count
        await forEach(repositories) { [self] in
            // The first look at many of them takes a while, and the user can be faster.
            if !$0.isRead { await $0.refresh() }
            if $0.state.remote != nil { await act($0) }
            waiting -= 1
        }
        waiting = 0
    }

    /// A few at a time, because hosts refuse many connections at once and the Mac has other things to do.
    private func forEach(_ repositories: [GitRepository], _ act: @escaping @MainActor (GitRepository) async -> Void) async {
        var rest = repositories[...]
        let workers = (0 ..< 4).map { _ in
            Task { while !Task.isCancelled, let repository = rest.popFirst() { await act(repository) } }
        }
        await withTaskCancellationHandler {
            for worker in workers { await worker.value }
        } onCancel: {
            for worker in workers { worker.cancel() }
        }
    }
}
