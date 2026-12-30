import Foundation
import Observation

/// Gets a repository from a host to this Mac.
@Observable
final class RepositoryClone {
    /// A repository that an account can see.
    struct Offer: Identifiable, Equatable {
        let account: HostAccount
        let repository: HostRepository
        /// Where it is on this Mac already.
        var folder: String?

        var id: String { "\(account.id) \(repository.path)" }
    }

    /// What is searched for, or the address of any repository.
    var text = ""
    var selection: Offer.ID?
    private(set) var offers: [Offer] = []
    private(set) var failures: [HostAccount.ID: HostFailure] = [:]
    /// How many accounts still have to answer.
    private(set) var waiting = 0

    /// The folder that the new one is made in.
    private(set) var parent: String
    private(set) var isRunning = false
    private(set) var progress: String?
    private(set) var failure: GitFailure?

    @ObservationIgnored let service: GitService
    @ObservationIgnored private let usualParent: String
    @ObservationIgnored private var isParentChosen = false
    @ObservationIgnored private var work: Task<GitRepository?, Never>?

    /// Enough for everyone who still looks for one by its name.
    private static let mostPages = 10

    /// The folder is taken where nothing says where the repository belongs.
    init(in folder: String, service: GitService) {
        self.service = service
        (parent, usualParent) = (folder.onDisk, folder.onDisk)
    }

    // MARK: - Offers

    /// Asks all accounts at the same time. Each page shows as soon as it is there.
    func look() async {
        if !service.list.isKnown {
            await service.list.update()
            suggestParent()
        }
        let accounts = service.accounts.accounts.filter(\.hasToken)
        (offers, failures, waiting) = ([], [:], accounts.count)
        for question in accounts.map({ account in Task { await read(account) } }) { await question.value }
    }

    private func read(_ account: HostAccount) async {
        defer { waiting -= 1 }
        var page: Int? = 1
        while let number = page, number <= Self.mostPages {
            do {
                let answer = try await service.accounts.ask(account) { try await $0.repositories(page: number) }
                guard !Task.isCancelled else { return }
                add(answer.items, of: account)
                page = answer.next
            } catch {
                failures[account.id] = error as? HostFailure ?? .noConnection
                return
            }
        }
    }

    private func add(_ repositories: [HostRepository], of account: HostAccount) {
        let here = Dictionary(service.list.repositories.compactMap { local in
            local.remote.flatMap { address in
                HostPages.host(of: address, ssh: service.ssh).map { ("\($0) \(address.path.lowercased())", local.id) }
            }
        }) { first, _ in first }
        let known = Set(offers.map { "\($0.account.host) \($0.repository.path)" })
        // Two accounts on the same host can both see a repository.
        offers = (offers + repositories.filter { !known.contains("\(account.host) \($0.path)") }.map { repository in
            Offer(
                account: account, repository: repository,
                folder: here["\(account.hostName) \(repository.path.lowercased())"]
            )
        })
        .sorted { ($0.repository.changed ?? .distantPast) > ($1.repository.changed ?? .distantPast) }
    }

    /// An address that someone pasted, or typed as "group/project" on a page of the host.
    var typedAddress: RemoteAddress? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacing(#/^git clone\s+/#, with: "")
        guard text.contains("://") || text.contains(#/^[^\s\/]+@[^\s\/]+:\S+$/#), let address = RemoteAddress(text),
              address.path.contains("/") else { return nil }
        return address
    }

    /// What fits the text, the best first.
    var found: [Offer] {
        SearchRank.sort(offers, by: text, name: \.repository.name, note: \.repository.path)
    }

    var selected: Offer? { typedAddress == nil ? found.first { $0.id == selection } : nil }

    /// The address that is cloned, in the way in which the neighbors of the repository or its account sign in.
    var address: RemoteAddress? {
        if let typed = typedAddress { return account(for: typed).map { $0.address(of: typed.path) } ?? typed }
        return selected.map { address(of: $0) }
    }

    /// An address from the browser does not say how to sign in. One for SSH does.
    private func account(for address: RemoteAddress) -> HostAccount? {
        guard address.access == .web, let account = service.accounts.account(for: address, ssh: service.ssh) else { return nil }
        return account.sshHost == nil ? nil : account
    }

    private func address(of offer: Offer) -> RemoteAddress {
        var account = offer.account
        let owner = offer.repository.owner
        let ssh = service.ssh
        let neighbor = service.list.repositories.lazy.compactMap(\.remote).first { $0.owner == owner && account.has($0, ssh: ssh) }
        if let neighbor { account.sshHost = neighbor.access == .ssh ? neighbor.server : nil }
        return account.address(of: offer.repository.path)
    }

    // MARK: - Folder

    /// Where the repositories of the same group are, or the folder from the start.
    func suggestParent() {
        guard !isParentChosen else { return }
        parent = address.flatMap { service.list.places.folders(for: $0).first } ?? usualParent
    }

    func choose(parent: String) {
        (self.parent, isParentChosen) = (parent.onDisk, true)
    }

    var folder: String? { address.map { parent + "/" + $0.name } }

    /// Why it cannot go there.
    var problem: String? {
        guard let folder, FileManager.default.fileExists(atPath: folder) else { return nil }
        let isEmpty = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.isEmpty == true
        return isEmpty ? nil : "\(folder.abbreviatingHome) is already there"
    }

    var canRun: Bool { !isRunning && address != nil && problem == nil }

    // MARK: - Doing

    /// Returns the repository, or nil if it did not work.
    func run() -> Task<GitRepository?, Never>? {
        guard canRun, let address, let folder, let git = service.program else { return nil }
        let account = selected?.account ?? service.accounts.account(for: address, ssh: service.ssh)
        (isRunning, failure) = (true, nil)
        let task = Task { () -> GitRepository? in
            defer { (isRunning, progress) = (false, nil) }
            do {
                return try await clone(address, as: account, to: folder, with: git)
            } catch is CancellationError {
                return nil
            } catch {
                failure = GitFailure(error)
                return nil
            }
        }
        work = task
        return task
    }

    func stop() { work?.cancel() }

    private func clone(
        _ address: RemoteAddress, as account: HostAccount?, to folder: String, with git: GitProgram
    ) async throws -> GitRepository {
        let access = await service.access(to: address, as: account)
        try await git.run(
            ["clone", "--progress", "--", address.text, folder], in: "/", with: access, timeout: .seconds(7200)
        ) { [weak self] text in
            Task { @MainActor in if let new = GitProgram.progress(in: text) { self?.progress = new } }
        }
        guard let place = GitFolder(root: folder) else { throw GitFailure(.notThere) }
        let shell = GitShell(program: git, folder: place, access: access)
        if let account { try await service.remember(account, for: address, with: shell) }
        if let identity = identity(for: address, of: account), try await identity != shell.state().config.identity {
            try await shell("config", "user.name", identity.name)
            try await shell("config", "user.email", identity.email)
        }
        let repository = service.repository(place)
        await repository.refresh()
        repository.say(await parts(of: folder, shell))
        await service.list.update()
        return repository
    }

    /// The one that the repositories of the same group have, or the one of the account.
    private func identity(for address: RemoteAddress, of account: HostAccount?) -> GitIdentity? {
        let neighbors = service.list.repositories.filter {
            $0.remote?.owner == address.owner && $0.remote?.server == address.server
        }
        let counts = Dictionary(grouping: neighbors.compactMap(\.identity)) { $0 }.mapValues(\.count)
        if let (identity, count) = counts.max(by: { $0.value < $1.value }), count * 2 > neighbors.count { return identity }
        return account?.identity
    }

    /// Gets the repositories inside of it, which can be ones that the account may not see.
    private func parts(of folder: String, _ git: GitShell) async -> GitNotice {
        let name = folder.folderName
        guard FileManager.default.fileExists(atPath: folder + "/.gitmodules") else {
            return GitNotice(text: "\(name) is on this Mac")
        }
        do {
            try await git("submodule", "update", "--init", "--recursive", "--quiet")
            return GitNotice(text: "\(name) is on this Mac, with its submodules")
        } catch {
            return GitNotice(text: "\(name) is on this Mac, but its submodules could not be fetched")
        }
    }
}
