import Foundation

/// The branches of a repository.
extension GitRepository {
    /// The latest first. A branch of a remote that is also on this Mac is left out.
    func branches() async -> [GitBranch] {
        guard let program = service.program else { return [] }
        let all = GitBranch.list(await program.answer(GitBranch.arguments, in: folder.root) ?? "")
        let (here, there) = (all.filter { !$0.isRemote }, all.filter(\.isRemote))
        let names = Set(here.map(\.name))
        return here.map { otherSide(of: $0, in: there) } + there.filter { !names.contains($0.localName) }
    }

    /// A branch can follow another one, such as "origin/main" where it began. What it lacks there, or that someone
    /// deleted that one, says nothing about the branch itself.
    private func otherSide(of branch: GitBranch, in others: [GitBranch]) -> GitBranch {
        guard !state.config.followsItself(branch.name) else { return branch }
        var branch = branch
        let name = (state.config.remote(of: branch.name)?.name ?? "origin") + "/" + branch.name
        branch.upstream = others.contains { $0.name == name } ? name : nil
        (branch.isUpstreamGone, branch.ahead, branch.behind) = (false, 0, 0)
        if branch.isCurrent { (branch.ahead, branch.behind) = (status.ahead, status.behind) }
        return branch
    }

    /// What happens with changes that are not committed when the branch changes.
    enum Luggage {
        /// They come along where they do not get in the way.
        case keep
        /// They come along also where they do.
        case bring
        /// They stay behind, set aside.
        case leave
    }

    @discardableResult
    func switchTo(_ branch: GitBranch, _ luggage: Luggage = .keep, leavesCommits: Bool = false) -> Task<Bool, Never> {
        let arguments = branch.isRemote ? ["switch", "--track", branch.name] : ["switch", branch.name]
        return run(.switching, remedies: { [self] in
            remedies(for: $0, to: branch.localName, luggage, leavesCommits) {
                self.switchTo(branch, $0, leavesCommits: $1)
            }
        }) { [self] git in
            let isAside = try await go(to: branch.name, arguments, luggage, leavesCommits: leavesCommits, git)
            return GitNotice(text: "On \(branch.localName)" + (isAside ? ", your changes are set aside" : ""))
        }
    }

    /// Starts a branch at the current commit or at another one, and switches to it.
    @discardableResult
    func createBranch(
        _ name: String, from start: String? = nil, _ luggage: Luggage = .keep, leavesCommits: Bool = false
    ) -> Task<Bool, Never> {
        run(.creatingBranch, remedies: { [self] in
            remedies(for: $0, to: name, luggage, leavesCommits) {
                self.createBranch(name, from: start, $0, leavesCommits: $1)
            }
        }) { [self] git in
            guard let start else {
                try await git("switch", "--create", name)
                return GitNotice(text: "On the new branch \(name)")
            }
            // It would follow a branch of a remote that it starts at, but it is not that one.
            let arguments = ["switch", "--create", name, "--no-track", start]
            let isAside = try await go(to: start, arguments, luggage, leavesCommits: leavesCommits, git)
            return GitNotice(text: "On the new branch \(name)" + (isAside ? ", your changes are set aside" : ""))
        }
    }

    /// Returns whether changes stayed behind.
    private func go(
        to place: String, _ arguments: [String], _ luggage: Luggage, leavesCommits: Bool, _ git: GitShell
    ) async throws -> Bool {
        if !leavesCommits, case let count = await git.looseCommits(), count > 0 { throw GitFailure(.looseCommits(count)) }
        switch luggage {
        case .keep:
            try await git.run(arguments)
        case .bring:
            try await withChangesAside(git, meeting: place) { try await git.run(arguments) }
        case .leave:
            let stash = try await git.setAside("Work on \(state.headName)")
            do {
                try await git.run(arguments)
            } catch {
                if let stash { try? await git.bringBack(stash) }
                throw error
            }
            return stash != nil
        }
        return false
    }

    private func remedies(
        for failure: GitFailure, to place: String, _ luggage: Luggage, _ leavesCommits: Bool,
        again: @escaping (Luggage, Bool) -> Void
    ) -> [GitTrouble.Remedy] {
        switch failure.reason {
        case .changesInTheWay where luggage == .keep: [
                GitTrouble.Remedy(
                    title: "Take Them Along", help: "Puts your changes on top of \(place). Some can conflict."
                ) { again(.bring, leavesCommits) },
                GitTrouble.Remedy(
                    title: "Set Aside", help: "Keeps your changes in the list “Set aside”, from where you can bring them back."
                ) { again(.leave, leavesCommits) },
            ]
        case .looseCommits: [
                GitTrouble.Remedy(title: "New Branch…", help: "Gives them a name, and you can switch after.") { [self] in
                    service.onNewBranch(self)
                },
                GitTrouble.Remedy(
                    title: "Leave Them", help: "Switches without them. Git deletes them after some weeks."
                ) { again(luggage, true) },
            ]
        default: []
        }
    }

    /// Takes commits that the host does not want on this branch to a new one, and puts this one back.
    @discardableResult
    func moveCommits(to name: String) -> Task<Bool, Never> {
        run(.creatingBranch) { [self] git in
            guard let old = status.branch else { return nil }
            try await git("switch", "--create", name)
            if let upstream = status.upstream, !status.isUpstreamGone { try await git("branch", "--force", old, upstream) }
            return GitNotice(text: "Your commits are on \(name)")
        }
        .then { self.publish() }
    }

    @discardableResult
    func rename(_ branch: GitBranch, to name: String) -> Task<Bool, Never> {
        run(.creatingBranch) { git in
            try await git("branch", "--move", branch.name, name)
            return GitNotice(text: "\(branch.name) is now \(name)")
        }
    }

    /// Deletes branches on this Mac. The ones on the host stay.
    @discardableResult
    func delete(_ branches: [GitBranch], evenUnmerged: Bool = false) -> Task<Bool, Never> {
        run(.deletingBranch, remedies: { [self] failure in
            failure.reason == .unmerged ? [GitTrouble.Remedy(
                title: "Delete Anyway", help: "You can take it back right after."
            ) { self.delete(branches, evenUnmerged: true) }] : []
        }) { [self] git in
            let config = state.config
            for branch in branches { try await git.check(branch.name, isAt: branch.commit) }
            for branch in branches { try await git("branch", evenUnmerged ? "-D" : "-d", branch.name) }
            let text = branches.count == 1 ? "\(branches[0].name) is deleted" : "\(branches.count) branches are deleted"
            return GitNotice(text: text) { [self] in
                for branch in branches { restore(branch.name, at: branch.commit, config.settings(of: branch.name)) }
            }
        }
    }

    func restore(_ name: String, at commit: String, _ settings: [(name: String, value: String)]) {
        run(.undoing) { git in
            try await git("branch", "--no-track", name, commit)
            for setting in settings { try await git("config", "--add", setting.name, setting.value) }
            return GitNotice(text: "\(name) is back")
        }
    }

    /// Brings the commits of another branch into the current one.
    @discardableResult
    func merge(_ branch: GitBranch, settingAside: Bool = false) -> Task<Bool, Never> {
        run(.merging, remedies: { [self] failure in
            remedies(for: failure, isAside: settingAside) { self.merge(branch, settingAside: true) }
        }) { [self] git in
            let now = try await git.state()
            try await join(branch.name, .merge, git, now.status, settingAside: settingAside)
            let isSame = try await git.base() == now.status.commit
            return GitNotice(text: isSame ? "\(branch.name) has nothing new" : "\(branch.name) is merged into \(now.headName)")
        }
    }
}

private nonisolated extension GitShell {
    /// How many commits are hard to find again once git goes somewhere else, because no branch has them.
    func looseCommits() async -> Int {
        guard await answer("symbolic-ref", "--quiet", "HEAD") == nil else { return 0 }
        let count = await answer("rev-list", "--count", "--max-count=1000", "HEAD", "--not", "--glob=*")
        return count.flatMap { Int($0.trimmed) } ?? 0
    }
}
