import Foundation
import Observation

/// Makes a repository on this Mac and on a host. When a step does not work, it goes on from there.
@Observable
final class RepositoryCreation {
    /// What is there already.
    enum Start: Hashable {
        /// Nothing. The folder is made inside of another one.
        case nothing
        /// A folder without a repository.
        case folder
        /// A repository that is only on this Mac.
        case repository
    }

    /// Where the repository goes, besides this Mac.
    enum Destination: Hashable {
        case undecided, nowhere
        case host(RepositoryTarget)
    }

    /// A place that the repositories around the folder speak for.
    struct Suggestion: Identifiable, Equatable {
        let target: RepositoryTarget
        let guess: RepositoryPlaces.Guess

        var id: RepositoryTarget { target }
    }

    /// Whether the name can be used on the host.
    enum Availability: Equatable {
        case unknown, checking, free, taken
        /// Someone made it before, and nothing is in it.
        case unused
    }

    enum Step: Hashable {
        case local, commit, group(String), host, connect, push
    }

    /// Whether it begins here, and not with a repository that only has to be published.
    let isNew: Bool
    /// Whether another folder can still be taken.
    private(set) var canChooseFolder: Bool
    private(set) var start: Start
    /// The folder of the repository, or the one around it as long as there is nothing.
    private(set) var folder: String
    /// The name of a repository around the folder. It would take the new one for a part of itself.
    private(set) var outer: String?
    var name = ""
    private(set) var destination = Destination.undecided
    /// Who may see it. One that is on the host already keeps what it has, and a place can allow less than what the user
    /// chose. Then the most private one counts.
    var visibility: HostVisibility {
        get {
            let allowed = target?.place.visibilities ?? HostVisibility.allCases
            return existing?.visibility
                ?? (allowed.contains(visibilityChoice) ? visibilityChoice : allowed.first ?? .private)
        }
        set { visibilityChoice = newValue }
    }
    private var visibilityChoice = HostVisibility.private
    /// The repository on the host if it is there and nothing is in it, from before or from here.
    private(set) var existing: HostRepository?
    var summary = ""
    /// Nil leaves it to the settings of git.
    private(set) var identity: GitIdentity?
    /// An empty one does, unless the user does not want it.
    var startsWithReadme: Bool {
        get { readmeChoice ?? isEmpty }
        set { readmeChoice = newValue }
    }
    private var readmeChoice: Bool?
    /// What the first commit leaves out for good, by the lines for the list of git.
    var leftOut: Set<String> = []

    /// Nil until the folder was read.
    private(set) var content: FolderContent?
    private(set) var contentFailure: GitFailure?
    private(set) var suggestions: [Suggestion] = []
    private(set) var isLooking = true
    /// Where each account can have repositories, or why it does not say so.
    private(set) var places: [HostAccount.ID: Result<[HostPlace], HostFailure>] = [:]
    private(set) var availability = Availability.unknown
    /// Who the commits are from by the settings of git.
    private(set) var usualIdentity = GitIdentity(name: "", email: "")

    /// What has to be done. Empty until it starts.
    private(set) var steps: [Step] = []
    private(set) var done: Set<Step> = []
    private(set) var isRunning = false
    private(set) var failure: GitFailure?
    /// How far a long step is.
    private(set) var progress: String?
    private(set) var repository: GitRepository?
    /// Whether the folder was made here too, so that nobody can be in it yet.
    private(set) var madeFolder = false

    @ObservationIgnored let service: GitService
    @ObservationIgnored private var isDestinationChosen = false
    @ObservationIgnored private var isIdentityChosen = false
    /// Whether the remote is from here, as after a push that did not work.
    @ObservationIgnored private var isConnected = false
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ start: Start, in folder: String, service: GitService) {
        self.service = service
        (self.start, self.folder) = (start, folder)
        isNew = start != .repository
        canChooseFolder = isNew
        begin(start, in: folder)
    }

    /// Publishes a repository that is only on this Mac.
    convenience init(publishing repository: GitRepository) {
        self.init(.repository, in: repository.folder.root, service: repository.service)
        self.repository = repository
    }

    /// What a new repository most likely starts with, as seen from a folder.
    static func beginning(in folder: String, repository: GitFolder?, service: GitService) -> (Start, folder: String) {
        if let repository { return (.nothing, (repository.root as NSString).deletingLastPathComponent) }
        let folder = folder.onDisk
        let holdsOthers = service.list.repositories.contains { $0.id.hasPrefix(folder + "/") }
        if holdsOthers { return (.nothing, folder) }
        return GitFolder.canBeCreated(in: folder)
            ? (.folder, folder)
            : (.nothing, service.list.folders.first ?? FileManager.default.homeDirectoryForCurrentUser.path)
    }

    func begin(_ start: Start, in folder: String) {
        let folder = folder.onDisk
        (self.start, self.folder) = (start, folder)
        if start != .nothing { name = RepositoryPlaces.addressName(folder.folderName) }
        (content, contentFailure, leftOut, failure) = (nil, nil, [], nil)
        (availability, existing) = (.unknown, nil)
        (repository, readmeChoice) = (nil, nil)
        // A repository is on this Mac already, so it can only go to a host.
        if start == .repository, destination == .nowhere { isDestinationChosen = false }
        if !isDestinationChosen { destination = .undecided }
        let around = GitFolder.find(around: folder)
        outer = around.flatMap { start != .nothing && $0.root == folder ? nil : $0.root.folderName }
    }

    /// Takes a folder that the user chose, with or without a repository in it.
    func take(_ folder: String) {
        begin(start == .nothing ? .nothing : GitFolder(root: folder) == nil ? .folder : .repository, in: folder)
    }

    // MARK: - What it is

    /// The name in the address on the host, and of a new folder.
    var addressName: String { RepositoryPlaces.addressName(name) }
    var root: String { start == .nothing ? folder + "/" + addressName : folder }

    var target: RepositoryTarget? { if case let .host(target) = destination { target } else { nil } }
    var hostTitle: String { target?.account.hostTitle ?? "the host" }

    /// The page that the repository will have.
    var page: HostPages? {
        guard let target, !addressName.isEmpty else { return nil }
        return HostPages(
            target.address(of: addressName), ssh: service.ssh, kind: target.account.kind, port: target.account.port
        )
    }

    /// Why the name does not work. Nil for an empty one, which nobody has to be told about.
    var nameProblem: String? {
        guard !addressName.isEmpty else { return nil }
        if start == .nothing, FileManager.default.fileExists(atPath: root) { return "\(root.abbreviatingHome) is already there" }
        if addressName.hasSuffix(".git") { return "The name cannot end in .git" }
        return availability == .taken ? "\(hostTitle) already has a repository with this name" : nil
    }

    /// Why the folder does not work.
    var folderProblem: String? {
        if let failure = contentFailure { return failure.title() }
        guard !isConnected, let remote = repository?.state.remote else { return nil }
        return "\(folder.folderName) is already connected to \(remote.address.path)"
    }

    /// Whether the folder has nothing that a first commit could take.
    var isEmpty: Bool { start == .nothing || content?.isEmpty == true }
    private var hasCommits: Bool { start == .repository && repository?.status.commit != nil }
    var needsCommit: Bool { !hasCommits && (isEmpty ? startsWithReadme : true) }

    /// How many files the first commit takes.
    var fileCount: Int {
        guard let content else { return 0 }
        let kept = content.suspects.filter { !leftOut.contains($0.id) }
        return content.files + kept.count
    }

    /// Whether git has no name for the commit.
    var needsIdentity: Bool { needsCommit && identity == nil && !usualIdentity.isComplete }

    var canRun: Bool {
        guard !isRunning, !addressName.isEmpty, nameProblem == nil, folderProblem == nil, destination != .undecided,
              !needsIdentity else { return false }
        return (start == .nothing || hasCommits || content != nil) && !plan().isEmpty
    }

    // MARK: - Looking

    /// What `look` depends on. Nil while the steps change something in it.
    var subject: [String]? {
        guard steps.isEmpty else { return nil }
        return ["\(start)", folder] + service.accounts.accounts.filter(\.hasToken).map(\.id.uuidString)
    }

    /// Reads the folder and finds a place for it.
    func look() async {
        async let read: Void = readFolder()
        async let found: Void = findPlaces()
        _ = await (read, found)
    }

    private func readFolder() async {
        guard let git = service.program else { return }
        let (start, folder) = (start, folder)
        /// What was read must not end up with another folder that the user took in the meantime.
        func isCurrent() -> Bool { !Task.isCancelled && (self.start, self.folder) == (start, folder) }

        let place = FileManager.default.fileExists(atPath: folder) ? folder : "/"
        let output = await git.answer(GitConfig.arguments, in: place)
        guard isCurrent() else { return }
        if let output { usualIdentity = GitConfig(output).identity }
        if start == .repository, repository == nil, let place = GitFolder(root: folder) {
            let repository = service.repository(place)
            await repository.refresh()
            guard isCurrent() else { return }
            self.repository = repository
        }
        guard start != .nothing, !hasCommits else { return }
        do {
            let new = try await FolderContent.read(folder, with: git)
            guard isCurrent() else { return }
            // Someone who goes back finds their choices as they were.
            let known = content?.suspects ?? []
            leftOut.formUnion(new.suspects.filter { !known.contains($0) }.map(\.id))
            content = new
        } catch {
            if isCurrent() { contentFailure = GitFailure(error) }
        }
    }

    private func findPlaces() async {
        isLooking = true
        // One that was cancelled has a new one in its place.
        defer { if !Task.isCancelled { isLooking = false } }
        if !service.list.isKnown { await service.list.update() }
        await readPlaces()
        guard !Task.isCancelled else { return }
        // The place does not depend on the name, which mostly comes later.
        let around = start == .nothing ? folder : (folder as NSString).deletingLastPathComponent
        var found: [Suggestion] = []
        for guess in service.list.places.owners(in: around) where found.count < 3 {
            guard let target = target(for: guess), !found.contains(where: { $0.target.owner == target.owner }) else { continue }
            found.append(Suggestion(target: target, guess: guess))
        }
        suggestions = found
        guard !isDestinationChosen else { return }
        let first = found.first?.target ?? service.accounts.accounts.lazy.compactMap { self.home(of: $0) }.first
        go(to: first.map(Destination.host) ?? (start == .repository ? .undecided : .nowhere))
    }

    /// Asks every account at the same time where it can have repositories.
    func readPlaces(isFresh: Bool = false) async {
        let accounts = service.accounts.accounts.filter(\.hasToken)
        let questions = accounts.map { account in
            Task { () -> Result<[HostPlace], HostFailure> in
                do { return try await .success(service.accounts.places(of: account, isFresh: isFresh)) } catch {
                    return .failure(error as? HostFailure ?? .noConnection)
                }
            }
        }
        for (account, question) in zip(accounts, questions) { places[account.id] = await question.value }
    }

    /// The place that repositories on this Mac speak for, if an account may use it. The name for the host in their
    /// addresses comes along, because it stands for a key.
    private func target(for guess: RepositoryPlaces.Guess) -> RepositoryTarget? {
        let address = RemoteAddress(guess.access, at: guess.host, path: guess.owner + "/x")
        if var account = service.accounts.account(for: address, ssh: service.ssh), account.hasToken,
           case let .success(places) = places[account.id] {
            account.sshHost = guess.access == .ssh ? guess.host : nil
            if let target = RepositoryTarget(guess.owner, of: account, in: places) { return target }
        }
        return RepositoryTarget(pushingTo: guess, ssh: service.ssh)
    }

    private func home(of account: HostAccount) -> RepositoryTarget? {
        guard case let .success(places) = places[account.id],
              let place = places.first(where: { $0.isPersonal && $0.takesRepositories }) else { return nil }
        return RepositoryTarget(account: account, place: place)
    }

    // MARK: - Choosing

    func choose(_ destination: Destination) {
        isDestinationChosen = true
        go(to: destination)
    }

    private func go(to new: Destination) {
        guard destination != new else { return }
        (destination, availability, existing) = (new, .unknown, nil)
        if !isIdentityChosen { identity = usualIdentity(at: target) }
    }

    func choose(_ identity: GitIdentity?) {
        isIdentityChosen = true
        self.identity = identity
    }

    /// The one that the repositories in the same place have, or the one of the account.
    private func usualIdentity(at target: RepositoryTarget?) -> GitIdentity? {
        let neighbors = suggestions.first { $0.target.owner == target?.owner }?.guess.identity
        return neighbors ?? target?.account.identity
    }

    /// Everyone that the commits could be from.
    var identities: [GitIdentity] {
        let all = [identity, usualIdentity(at: target)] + service.accounts.accounts.map(\.identity)
            + suggestions.map(\.guess.identity)
        var seen: Set<String> = [usualIdentity.email]
        return all.compactMap(\.self).filter { $0.isComplete && seen.insert($0.email).inserted }
    }

    // MARK: - Name

    /// Changes with everything that decides whether the name is free.
    var question: [String] { [target?.account.id.uuidString ?? "", target?.owner ?? "", addressName] }

    /// Asks the host about the name, once nobody types any more.
    func checkName() async {
        (availability, existing) = (.unknown, nil)
        guard let target, !addressName.isEmpty, target.account.hasToken else { return }
        guard target.missing.isEmpty else { return availability = .free }
        availability = .checking
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let path = target.owner + "/" + addressName
        let answer = try? await service.accounts.ask(target.account) { client in
            Result<HostRepository?, HostFailure>.success(try await client.repository(at: path))
        }
        guard !Task.isCancelled else { return }
        switch answer {
        case .success(nil): availability = .free
        case let .success(repository?) where repository.isEmpty: (availability, existing) = (.unused, repository)
        case .success: availability = .taken
        case .failure, nil: availability = .unknown
        }
    }

    // MARK: - Doing

    private func plan() -> [Step] {
        var steps: [Step] = start == .repository ? [] : [.local]
        if needsCommit { steps.append(.commit) }
        guard let target else { return steps }
        steps += target.missing.map(Step.group)
        if !target.isMadeByPush, availability != .unused { steps.append(.host) }
        return steps + [needsCommit || hasCommits ? .push : .connect]
    }

    /// The step that runs, or that did not work.
    var current: Step? { steps.first { !done.contains($0) } }
    var isDone: Bool { !steps.isEmpty && current == nil }

    /// Starts, or goes on with the step that did not work.
    @discardableResult
    func run() -> Task<Void, Never>? {
        guard !isRunning else { return nil }
        if steps.isEmpty { steps = plan() }
        // Someone who starts it agrees with the place that was suggested.
        isDestinationChosen = true
        (failure, isRunning) = (nil, true)
        let task = Task {
            while let step = current, !Task.isCancelled {
                do {
                    try await perform(step)
                    done.insert(step)
                } catch is CancellationError {
                    break
                } catch {
                    failure = GitFailure(error)
                    if step == .host, failure?.reason == .host(.taken) { availability = .taken }
                    break
                }
                progress = nil
            }
            if isDone { await finish() }
            (isRunning, progress) = (false, nil)
        }
        work = task
        return task
    }

    func stop() { work?.cancel() }

    /// Lets the user change something. What is done stays done.
    func goBack() {
        guard !isRunning else { return }
        if done.contains(.host) { availability = .unused }
        (steps, done, failure) = ([], [], nil)
    }

    private func perform(_ step: Step) async throws {
        guard let git = service.program else { return }
        switch step {
        case .local: try await makeRepository(with: git)
        case .commit: try await commit(shell(git))
        case let .group(name): try await makeGroup(name)
        case .host: try await makeOnHost()
        case .connect: try await connect(shell(git))
        case .push: try await push(shell(git))
        }
    }

    private func shell(_ git: GitProgram) throws -> GitShell {
        guard let repository else { throw GitFailure(.notThere) }
        return GitShell(program: git, folder: repository.folder)
    }

    private func makeRepository(with git: GitProgram) async throws {
        let root = root
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let hasName = await git.answer(["config", "init.defaultBranch"], in: root) != nil
        try await git.run(["init", "--quiet"] + (hasName ? [] : ["--initial-branch=main"]), in: root)
        guard let folder = GitFolder(root: root) else { throw GitFailure(.notThere) }
        let repository = service.repository(folder)
        await repository.refresh()
        // From here on there is a repository. Another name only changes the one on the host.
        if start == .nothing { (content, madeFolder) = (FolderContent(), true) }
        (self.folder, self.repository, canChooseFolder) = (root, repository, false)
        start = .repository
    }

    private func commit(_ git: GitShell) async throws {
        let config = try await git.state().config
        if let identity, identity != config.identity {
            try await git("config", "user.name", identity.name)
            try await git("config", "user.email", identity.email)
        }
        let readme = URL(filePath: root).appending(path: "README.md")
        if startsWithReadme, !FileManager.default.fileExists(atPath: readme.path) {
            try Data("# \(name.trimmingCharacters(in: .whitespaces))\n".utf8).write(to: readme)
        }
        let patterns = (content?.suspects ?? []).filter { leftOut.contains($0.id) }.map(\.pattern)
        if !patterns.isEmpty { try GitIgnore.add(patterns, in: root) }
        try await git("add", "--all")
        // The list only counts for new files, and someone can have added these before.
        let added = try await FolderContent.added(patterns, in: root, with: git.program)
        if !added.isEmpty { try await git.run(["rm", "--quiet", "--cached", "--force", "-r"], files: added) }
        try await git("commit", "--quiet", "--message", "Initial commit")
        await repository?.refresh()
    }

    /// The group can be seen by as many as the repository, for which it is made.
    private func makeGroup(_ name: String) async throws {
        guard let target else { return }
        let (account, visibility) = (target.account, visibility)
        let group: HostPlace
        do {
            group = try await service.accounts.ask(account) { client in
                try await client.createGroup(name, path: name, in: target.place, visibility: visibility)
            }
        } catch HostFailure.taken {
            // Someone else made it in the meantime, or the answer to the last try was lost.
            let path = (target.place.path + "/" + name).lowercased()
            let places = try await service.accounts.places(of: account, isFresh: true)
            guard let there = places.first(where: { $0.path.lowercased() == path }) else { throw HostFailure.taken }
            group = there
        }
        destination = .host(RepositoryTarget(account: account, place: group, missing: Array(target.missing.dropFirst())))
    }

    private func makeOnHost() async throws {
        guard let target else { return }
        let (name, visibility, summary) = (addressName, visibility, summary.trimmingCharacters(in: .whitespacesAndNewlines))
        let path = target.owner + "/" + name
        existing = try await service.accounts.ask(target.account) { client in
            do {
                return try await client.createRepository(name, in: target.place, visibility: visibility, summary: summary)
            } catch HostFailure.taken {
                // It can be from the last try, if the answer was lost.
                guard let there = try await client.repository(at: path), there.isEmpty, there.visibility == visibility else {
                    throw HostFailure.taken
                }
                return there
            }
        }
    }

    private func connect(_ git: GitShell) async throws {
        guard let target else { return }
        let address = target.address(of: addressName)
        let hasOrigin = await git.answer("remote", "get-url", "origin") != nil
        isConnected = true
        try await git("remote", hasOrigin ? "set-url" : "add", "origin", address.text)
        if target.account.hasToken { try await service.remember(target.account, for: address, with: git) }
        await repository?.refresh()
    }

    private func push(_ git: GitShell) async throws {
        guard let target, let repository else { return }
        try await connect(git)
        var git = git
        git.access = await service.access(to: target.address(of: addressName), as: target.account)
        git.said = { [weak self] text in
            Task { @MainActor in if let new = GitProgram.progress(in: text) { self?.progress = new } }
        }
        let state = repository.state
        // The host takes the first branch that it gets for the main one.
        if let main = state.defaultBranch, !state.isOnDefaultBranch {
            try await git("push", "--set-upstream", "--progress", "origin", "refs/heads/\(main)")
        }
        try await repository.push(git, state)
    }

    private func finish() async {
        guard let repository else { return }
        await repository.refresh()
        if let target {
            let page = repository.pages?.start
            repository.say(GitNotice(
                text: "\(repository.name) is on \(target.account.hostTitle)",
                action: page.map { page in GitNotice.Action(title: "Open") { [service] in service.openPage(page) } }
            ))
            repository.askHostSoon()
            // The next question for a place should know the new groups.
            if target.place.number != nil { _ = try? await service.accounts.places(of: target.account, isFresh: true) }
        } else {
            repository.say(GitNotice(text: "\(repository.name) is a repository now"))
        }
        await service.list.update()
    }
}
