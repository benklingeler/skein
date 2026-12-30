import Foundation
import Observation

/// A repository on this Mac, with everything that the windows show about it and everything they do with it.
@Observable
final class GitRepository: Identifiable {
    let folder: GitFolder
    private(set) var state = GitState()
    /// False until git told the state for the first time.
    private(set) var isRead = false
    /// What keeps git from telling the state.
    private(set) var problem: GitFailure?
    /// Counts the looks at the folder. A file that changes again has the same state, but another content.
    private(set) var looks = 0
    /// The message for the next commit, kept while the user looks at something else.
    var draft = ""
    /// What someone began to write for a request to merge the branch.
    var newRequest: RequestDraft?

    /// What the user asked for and is not done yet. One runs after another.
    private var jobs: [(activity: GitActivity, task: Task<Bool, Never>)] = []
    /// How far the first one is, such as "Receiving objects 45%".
    private(set) var progress: String?
    private(set) var trouble: GitTrouble?
    private(set) var notice: GitNotice?

    /// When the other side was asked last for new commits.
    private(set) var lastFetch: Date?
    /// Why it could not be asked in the background. Unless it passes by itself, that stops until the user asks.
    private(set) var fetchFailure: GitFailure?
    @ObservationIgnored private var lastTry: Date?

    /// The latest request to merge the branch, and what the host does with its last commit.
    private(set) var request: HostRequest?
    private(set) var checks: HostChecks?
    /// The branch that the two belong to.
    @ObservationIgnored private var askedBranch: String?
    @ObservationIgnored private(set) var lastQuestion: Date?
    /// The merged request after which a fetch looked for what the host deleted.
    @ObservationIgnored private var cleanedAfter: Int?

    @ObservationIgnored let service: GitService
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var quietFetch: Task<String, any Error>?
    @ObservationIgnored private var question: Task<Void, Never>?
    @ObservationIgnored private var nextRead: Task<Void, Never>?
    @ObservationIgnored private var lastRead: (end: ContinuousClock.Instant, duration: Duration)?
    /// How many reads began, and which of them the state is from.
    @ObservationIgnored private var reads = (begun: 0, shown: 0)
    @ObservationIgnored private var forgetNotice: Task<Void, Never>?

    init(folder: GitFolder, service: GitService) {
        self.folder = folder
        self.service = service
        lastFetch = folder.lastFetch
    }

    var id: String { folder.root }
    var name: String { folder.root.folderName }
    var status: GitStatus { state.status }

    // MARK: - Host

    /// The pages of the repository in the browser.
    var pages: HostPages? { state.remote.flatMap { service.pages(of: $0.address) } }
    var account: HostAccount? {
        guard let address = state.remote?.address else { return nil }
        let name = state.config[GitConfig.username(at: address.server)]
        return service.accounts.account(for: address, ssh: service.ssh, named: name)
    }
    /// What people call the other side.
    var hostName: String { pages?.name ?? "the remote" }

    // MARK: - Reading

    /// Reads the state again. A picture of a state that a running command changes would not last.
    func refresh() async {
        guard let program = service.program else { return }
        reads.begun += 1
        let (number, start) = (reads.begun, ContinuousClock.now)
        do {
            let new = try await GitState.read(folder, with: program)
            guard isNews(number) else { return }
            if new != state { state = new }
            if problem != nil { problem = nil }
            // Someone resolved them in the terminal.
            if trouble?.failure.isConflict == true, new.status.conflicts.isEmpty { trouble = nil }
        } catch let failure as GitFailure {
            guard isNews(number) else { return }
            if problem != failure { problem = failure }
        } catch {
            return
        }
        lastRead = (.now, .now - start)
        looks += 1
        if !isRead { isRead = true }
        if let date = folder.lastFetch, date > lastFetch ?? .distantPast { lastFetch = date }
        if askedBranch != state.headName { forgetHost() }
    }

    /// A read that began later can be done first. What the older one found is no news then.
    private func isNews(_ read: Int) -> Bool {
        guard read > reads.shown else { return false }
        reads.shown = read
        return true
    }

    /// Something in the folder changed. An agent can change files all the time, so the pause between two looks grows
    /// with the time that git needs for one.
    func refreshSoon() {
        guard nextRead == nil else { return }
        let pause = lastRead.map { min(max(.seconds(1), $0.duration * 10), .seconds(10)) - (.now - $0.end) } ?? .zero
        nextRead = Task { [weak self] in
            try? await Task.sleep(for: max(.milliseconds(150), pause))
            guard !Task.isCancelled, let self else { return }
            nextRead = nil
            await refresh()
        }
    }

    // MARK: - Host state

    private func forgetHost() {
        (request, checks, askedBranch, lastQuestion) = (nil, nil, nil, nil)
    }

    /// Asks the host about the branch. One question after another, so that an old answer never replaces a newer one.
    func askHost() async {
        let previous = question
        let next = Task {
            await previous?.value
            await askNow()
        }
        question = next
        await next.value
    }

    /// Without an account or a branch on the host, nothing is known.
    private func askNow() async {
        guard let account, account.hasToken, let pages, let branch = state.remoteBranch,
              let upstream = status.upstream, let program = service.program else { return forgetHost() }
        let head = state.headName
        lastQuestion = .now
        let isGone = status.isUpstreamGone
        let commit = isGone
            ? status.commit : await program.answer(["rev-parse", "refs/remotes/\(upstream)"], in: folder.root)?.trimmed
        let path = pages.path
        var found: HostRequest?
        if !state.isOnDefaultBranch {
            do {
                found = try await service.accounts.ask(account) { try await $0.request(from: branch, in: path) }
            } catch { return }
        }
        // A token can be allowed to see requests, but no checks.
        var results: HostChecks?
        if !isGone {
            results = try? await service.accounts.ask(account) { [found] client in
                try await client.checks(of: branch, commit: commit ?? branch, request: found, in: path)
            }
        }
        guard head == state.headName else { return }
        askedBranch = head
        // One that ended before the last commit says nothing about that commit.
        let new = found.flatMap { $0.isOpen || $0.commit == nil || $0.commit == commit ? $0 : nil }
        if request != new { request = new }
        if checks != results { checks = results }
        // Hosts can delete a branch after the merge, which only a fetch shows.
        if let new, new.state == .merged, !isGone, cleanedAfter != new.number, await fetchQuietly(forgetsDeleted: true) {
            cleanedAfter = new.number
        }
    }

    /// Whether the host merged everything that is on the branch.
    var isFinished: Bool { request?.state == .merged && request?.commit == status.commit }

    /// Whether the branch has something on the host that nobody asked to merge yet.
    var canAskForMerge: Bool {
        guard let kind = pages?.kind, kind != .other, state.operation == nil, state.remoteBranch != nil else { return false }
        return !status.isUpstreamGone && state.defaultBranch != nil && !state.isOnDefaultBranch && !state.isMerged
            && request?.isOpen != true && !isFinished
    }

    /// The host needs a moment to notice a push.
    func askHostSoon() {
        Task { [weak self] in
            for pause in [2, 6, 15] {
                try? await Task.sleep(for: .seconds(pause))
                await self?.askHost()
            }
        }
    }

    func set(_ request: HostRequest) {
        self.request = request
        askedBranch = state.headName
    }

    // MARK: - Work

    /// What runs because the user asked for it, from the click on.
    var activity: GitActivity? { jobs.first?.activity }
    var isBusy: Bool { activity != nil }

    /// Runs git after everything that was asked for before. The work returns what to say when it is done.
    @discardableResult
    func run(
        _ activity: GitActivity, isQuick: Bool = false, remedies: ((GitFailure) -> [GitTrouble.Remedy])? = nil,
        _ work: @escaping (GitShell) async throws -> GitNotice?
    ) -> Task<Bool, Never> {
        let previous = queue
        let task = Task { [self] in
            defer {
                if !isQuick {
                    jobs.removeFirst()
                    progress = nil
                }
            }
            await previous?.value
            guard !Task.isCancelled, let program = service.program else { return false }
            // What was said before is about something else.
            if !isQuick { (trouble, notice) = (nil, nil) }
            var shell = GitShell(program: program, folder: folder)
            if activity.usesHost, let remote = state.remote {
                // Two at the same time get in each other's way.
                quietFetch?.cancel()
                _ = await quietFetch?.result
                shell.access = await service.access(to: remote.address, as: account)
            }
            shell.said = { text in Task { @MainActor in self.report(text) } }
            var isDone = false
            do {
                let notice = try await work(shell)
                if let notice { say(notice) }
                isDone = true
            } catch is CancellationError {
                // The user stopped it.
            } catch {
                let failure = GitFailure(error)
                trouble = GitTrouble(
                    activity: activity, failure: failure, host: hostName, remedies: remedies?(failure) ?? []
                )
            }
            await refresh()
            return isDone
        }
        if !isQuick { jobs.append((activity, task)) }
        queue = Task { _ = await task.value }
        return task
    }

    /// Ends what runs, such as a push that waits for tests.
    func stop() { jobs.first?.task.cancel() }

    private func report(_ text: String) {
        if activity != nil, let new = GitProgram.progress(in: text) { progress = new }
    }

    /// Whether the last look for new commits is too long ago. If that failed, the next try waits only a minute.
    func needsFetch(after pause: TimeInterval) -> Bool {
        let (last, pause) = fetchFailure == nil ? (lastFetch, pause) : (lastTry, 60)
        return last.map { -$0.timeIntervalSinceNow > pause } ?? true
    }

    /// Fetches without a word, and only if nothing else runs. Gives up until the next click if the user has to do
    /// something about it. Returns whether it worked.
    @discardableResult
    func fetchQuietly(forgetsDeleted: Bool = false) async -> Bool {
        guard activity == nil, quietFetch == nil, fetchFailure?.isPassing != false,
              let remote = state.remote, let program = service.program else { return false }
        lastTry = .now
        let fetch = Task {
            let access = await service.access(to: remote.address, as: account)
            let fetch = { [folder] (option: [String]) in
                try await program.run(
                    [
                        "-c", "gc.auto=0", "-c", "maintenance.auto=false", "fetch", "--quiet", "--no-write-fetch-head",
                        "--recurse-submodules=no",
                    ] + option + [remote.name], in: folder.root, with: access, timeout: .seconds(90)
                )
            }
            do {
                return try await fetch(forgetsDeleted ? ["--prune"] : [])
            } catch let failure as GitFailure where failure.reason == .nameInTheWay {
                // A new branch there has a part of the name of a deleted one, which is still known here.
                return try await fetch(["--prune"])
            }
        }
        quietFetch = fetch
        let result = await fetch.result
        quietFetch = nil
        switch result {
        case .success:
            fetched()
            await refresh()
            return true
        case let .failure(failure as GitFailure) where failure.reason != .locked:
            fetched(failure)
        case .failure:
            // The user or another git was faster.
            break
        }
        return false
    }

    /// The other side answered, so the background may ask again, or it did not.
    func fetched(_ failure: GitFailure? = nil) {
        lastTry = .now
        if failure == nil { lastFetch = .now }
        fetchFailure = failure
    }

    // MARK: - Words

    func say(_ notice: GitNotice) {
        self.notice = notice
        forgetNotice?.cancel()
        forgetNotice = Task { [weak self] in
            // One that can be taken back stays long enough to think about it.
            try? await Task.sleep(for: .seconds(notice.action == nil ? 5 : 12))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func dismiss() { trouble = nil }
}
