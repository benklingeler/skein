import Foundation

/// Fetch, pull and push.
extension GitRepository {
    /// Does the next step that the bar offers, as far as it needs no more words from the user.
    @discardableResult
    func sync() -> Task<Bool, Never>? {
        switch state.step {
        case .fetch: fetch()
        case .publish: publish()
        case .pull, .push, .sync: bringTogether()
        case .create, .finish, .none: nil
        }
    }

    @discardableResult
    func fetch() -> Task<Bool, Never> {
        run(.fetching, remedies: hostRemedies) { [self] git in
            let before = status
            try await fetch(git)
            let after = try await git.state().status
            return GitNotice(text: after.behind > before.behind
                ? "\(Self.count(after.behind, "new commit")) on \(hostName)" : "Nothing new on \(hostName)")
        }
    }

    private func fetch(_ git: GitShell) async throws {
        do {
            try await git.run(["fetch", "--prune", "--progress"] + (state.remote.map { [$0.name] } ?? []))
            fetched()
        } catch let failure as GitFailure {
            fetched(failure)
            throw failure
        }
    }

    /// Puts a branch on the other side for the first time.
    @discardableResult
    func publish() -> Task<Bool, Never> {
        run(.publishing, remedies: hostRemedies) { [self] git in
            let now = try await git.state()
            try await push(git, now)
            return GitNotice(text: "\(now.headName) is on \(hostName)")
        }
    }

    /// Gets the commits of the other side and pushes the ones of this side.
    @discardableResult
    func bringTogether(settingAside: Bool = false) -> Task<Bool, Never> {
        let activity: GitActivity = switch state.step {
        case .pull: .pulling
        case .push: .pushing
        default: .syncing
        }
        return run(activity, remedies: { [self] failure in
            remedies(for: failure, isAside: settingAside) { self.bringTogether(settingAside: true) } + hostRemedies(failure)
        }) { [self] git in
            var now = try await git.state()
            if now.status.behind == 0, now.status.ahead > 0 {
                do {
                    try await push(git, now)
                    return GitNotice(text: "Pushed \(Self.count(now.status.ahead, "commit"))")
                } catch let failure as GitFailure where failure.reason == .behind {
                    // Someone else pushed since the last look.
                }
            }
            try await fetch(git)
            now = try await git.state()
            let pulled = now.status.behind
            if pulled > 0 {
                try await integrate(git, now, settingAside: settingAside)
                now = try await git.state()
            }
            if now.status.ahead > 0 { try await push(git, now) }
            return GitNotice(text: Self.summary(pulled: pulled, pushed: now.status.ahead))
        }
    }

    private static func summary(pulled: Int, pushed: Int) -> String {
        switch (pulled, pushed) {
        case (0, 0): "Both sides are the same"
        case (_, 0): "Pulled \(count(pulled, "commit"))"
        case (0, _): "Pushed \(count(pushed, "commit"))"
        case (_, _): "Pulled \(pulled) and pushed \(count(pushed, "commit"))"
        }
    }

    /// Brings the branch to the other side, for the first time or with its new commits.
    func push(_ git: GitShell, _ now: GitState, replacing: Bool = false) async throws {
        guard let branch = now.status.branch, let remote = now.remote else { return }
        let options = (now.config.canFollowItself(branch) ? ["--set-upstream"] : [])
            + (replacing ? ["--force-with-lease", "--force-if-includes"] : [])
        let target = "refs/heads/\(branch):refs/heads/\(now.remoteBranch ?? branch)"
        try await git.run(["push", "--progress"] + options + [remote.name, target])
        fetched()
        askHostSoon()
    }

    /// Puts this side in place of the other, after commits that are already there were changed. Git refuses it when
    /// someone else pushed in the meantime.
    @discardableResult
    func replaceRemote() -> Task<Bool, Never> {
        run(.pushing, remedies: hostRemedies) { [self] git in
            try await push(git, state, replacing: true)
            return GitNotice(text: "\(hostName) has the branch as it is here")
        }
    }

    /// What helps when the host refuses something.
    func hostRemedies(_ failure: GitFailure) -> [GitTrouble.Remedy] {
        switch failure.reason {
        case .protected:
            [GitTrouble.Remedy(title: "New Branch…", help: "Takes your commits along to a new branch.") { [self] in
                service.onNewBranch(self)
            }]
        case .refusedKey, .signedOut, .notThere, .host(.signedOut), .host(.forbidden):
            [GitTrouble.Remedy(title: "Accounts…", help: "Shows which accounts are connected.") { [self] in
                service.onAccounts()
            }]
        default: []
        }
    }

    // MARK: - Both sides

    /// How the commits of another branch come into this one.
    enum Way: Equatable {
        /// There are no own ones.
        case fastForward
        case merge
        /// The own ones are put on top of the others.
        case rebase(keepsMerges: Bool)
    }

    /// Puts the commits of both sides in one line, or merges them, as the user has it in git.
    private func integrate(_ git: GitShell, _ now: GitState, settingAside: Bool) async throws {
        guard let upstream = now.status.upstream else { return }
        let way = try await way(git, now, from: upstream)
        try await Self.whole { [self] in
            try await join(upstream, way, git, now.status, settingAside: settingAside)
        }
    }

    private func way(_ git: GitShell, _ now: GitState, from upstream: String) async throws -> Way {
        guard now.status.ahead > 0 else { return .fastForward }
        switch now.config.pullStyle(of: now.status.branch) {
        case .merge?: return .merge
        case let .rebase(keepsMerges)?: return .rebase(keepsMerges: keepsMerges)
        case nil:
            // A merge that someone made here has a reason, and a rebase would take it apart.
            let hasMerges = try await git("rev-list", "--merges", "--count", "\(upstream)..HEAD").trimmed != "0"
            return service.settings.pullStyle == .rebase && !hasMerges ? .rebase(keepsMerges: false) : .merge
        }
    }

    /// Runs something to its end, also when the user stops the job. Half a rebase would leave the folder unusable.
    static func whole<Result: Sendable>(_ work: @escaping () async throws -> Result) async throws -> Result {
        let result = try await Task { try await work() }.value
        try Task.checkCancellation()
        return result
    }

    /// Brings the commits of another branch into this one. Changes that are not committed stay as they are. The ones in
    /// files that both sides changed only go along if the user wants it.
    func join(_ other: String, _ way: Way, _ git: GitShell, _ now: GitStatus, settingAside: Bool) async throws {
        let shared = await git.shared(now.changes, with: other)
        guard shared.isEmpty || settingAside else {
            throw GitFailure(.changesInTheWay, said: shared.map(\.path).joined(separator: "\n"))
        }
        guard case let .rebase(keepsMerges) = way else {
            let command = ["-c", "stash.index=false", "merge", way == .merge ? "--no-edit" : "--ff-only", other]
            // Git begins no merge while something is chosen for the next commit, in whatever file it is.
            if shared.isEmpty, way == .fastForward || now.staged.isEmpty {
                try await git.run(command)
            } else {
                try await withChangesAside(git, meeting: other) { try await git.run(command) }
            }
            return
        }
        // A rebase needs a folder without changes, and can put them away and bring them back by itself.
        let adopted = shared.isEmpty ? [] : try await git.adoptNewFiles(of: other)
        let command = ["-c", "stash.index=true", "rebase", "--autostash"] + (keepsMerges ? ["--rebase-merges"] : [])
        do {
            try await lettingChangesBack(git) { try await git.run(command + [other]) }
        } catch {
            if GitOperation(in: folder) == nil, !GitFailure(error).isConflict {
                try? await git.run(["reset", "--quiet"], files: adopted)
            }
            throw error
        }
    }

    // MARK: - Finish

    /// Leaves a branch that is merged: gets the latest state of the default branch and deletes the old one.
    @discardableResult
    func finishBranch(settingAside: Bool = false) -> Task<Bool, Never> {
        let (seen, main) = (status, state.defaultBranch)
        return run(.finishing, remedies: { [self] failure in
            remedies(for: failure, isAside: settingAside) { self.finishBranch(settingAside: true) } + hostRemedies(failure)
        }) { [self] git in
            guard let branch = seen.branch, let commit = seen.commit, let main, branch != main else { return nil }
            let settings = state.config.settings(of: branch)
            try await git.check(branch, isAt: commit)
            try await Self.whole { [self] in
                if settingAside {
                    // It can be only on the other side until now.
                    let isHere = await git.answer("rev-parse", "--verify", "--quiet", "refs/heads/\(main)") != nil
                    let place = isHere ? "refs/heads/\(main)" : "refs/remotes/\(state.remote?.name ?? "origin")/\(main)"
                    try await withChangesAside(git, meeting: place) { try await git("switch", main) }
                } else {
                    try await git("switch", main)
                }
            }
            try await fetch(git)
            try await Self.whole { [self] in
                let now = try await git.state().status
                if let upstream = now.upstream, now.behind > 0, now.ahead == 0 {
                    do {
                        try await join(upstream, .fastForward, git, now, settingAside: settingAside)
                    } catch let failure as GitFailure where failure.reason == .changesInTheWay {
                        // The bar offers the pull next.
                    }
                }
                // After a squash, git does not see that the commits are part of the default branch.
                try await git.check(branch, isAt: commit)
                try await git("branch", "-D", branch)
            }
            return GitNotice(text: "On \(main), \(branch) is deleted") { [self] in restore(branch, at: commit, settings) }
        }
    }

    static func count(_ number: Int, _ word: String) -> String {
        guard number != 1 else { return "1 \(word)" }
        return "\(number.formatted(.number.locale(.interface))) \(word.hasSuffix("y") ? word.dropLast() + "ie" : word)s"
    }
}

nonisolated extension GitShell {
    /// An agent can commit on a branch after the user looked at it.
    func check(_ branch: String, isAt commit: String) async throws {
        let now = await answer("rev-parse", "--verify", "--quiet", "refs/heads/\(branch)")?.trimmed
        guard now == nil || now == commit else { throw GitFailure(.newCommits) }
    }
}
