import Foundation

/// Everything about a repository that the bar shows, read in one go.
nonisolated struct GitState: Equatable, Sendable {
    var status = GitStatus()
    var operation: GitOperation?
    /// Whether git put changes away for the operation, which come back when it ends.
    var hasChangesAside = false
    /// The branch that a rebase works on. Until it ends, git is on no branch.
    var rebasedBranch: String?
    var config = GitConfig()
    /// The branch that everything is merged into, as far as git knows it.
    var defaultBranch: String?
    /// Whether that branch has every commit of this one, on the other side.
    var isMerged = false

    /// More new files than this in one folder are no work of the user, such as downloaded packages.
    private static let mostNewFiles = 400

    @concurrent
    static func read(_ folder: GitFolder, with git: GitProgram) async throws -> GitState {
        async let status = git.run(GitStatus.arguments, in: folder.root, timeout: .seconds(60))
        async let config = git.run(GitConfig.arguments, in: folder.root)
        var state = GitState()
        state.status = try await GitStatus(status)
        state.config = try await GitConfig(config)
        state.operation = GitOperation(in: folder)
        state.hasChangesAside = state.operation != nil && GitOperation.hasChangesAside(in: folder)
        if case .rebase = state.operation { state.rebasedBranch = rebasedBranch(in: folder) }
        if let branch = state.status.branch, !state.config.followsItself(branch) {
            await state.findOtherSide(of: branch, in: folder, with: git)
        }
        state.defaultBranch = await defaultBranch(of: folder, state, with: git)
        if let remote = state.remote, let main = state.defaultBranch, state.status.commit != nil, !state.isOnDefaultBranch {
            state.isMerged = await git.answer(
                ["merge-base", "--is-ancestor", "HEAD", "refs/remotes/\(remote.name)/\(main)"], in: folder.root
            ) != nil
        }
        await state.expandFolders(of: folder, with: git)
        return state
    }

    private static func rebasedBranch(in folder: GitFolder) -> String? {
        ["rebase-merge", "rebase-apply"].lazy
            .compactMap { try? String(contentsOfFile: "\(folder.git)/\($0)/head-name", encoding: .utf8) }
            .map { $0.trimmed.replacing("refs/heads/", with: "") }
            .first
    }

    private static func defaultBranch(of folder: GitFolder, _ state: GitState, with git: GitProgram) async -> String? {
        let remote = state.remote?.name ?? "origin"
        let start = "refs/remotes/\(remote)/"
        if let head = await git.answer(["symbolic-ref", "--quiet", start + "HEAD"], in: folder.root)?.trimmed,
           head.hasPrefix(start) {
            return String(head.dropFirst(start.count))
        }
        let names = [state.config["init.defaultbranch"], "main", "master", "develop"].compactMap(\.self)
        let known = await git.answer(
            ["for-each-ref", "--format=%(refname:lstrip=2)"] + names.map { "refs/heads/\($0)" }, in: folder.root
        )?.split(separator: "\n").map(String.init) ?? []
        return names.first(where: known.contains)
    }

    /// What git compares the branch with can be another one, such as "origin/main" where it began. Its own other side has
    /// the same name. It can be there without git following it, after a push that only named it.
    private mutating func findOtherSide(of branch: String, in folder: GitFolder, with git: GitProgram) async {
        (status.upstream, status.isUpstreamGone, status.ahead, status.behind) = (nil, false, 0, 0)
        guard let remote, status.commit != nil else { return }
        let distance = await git.answer(
            ["rev-list", "--left-right", "--count", "HEAD...refs/remotes/\(remote.name)/\(branch)"], in: folder.root
        )?.split(whereSeparator: \.isWhitespace).compactMap { Int($0) } ?? []
        guard distance.count == 2 else { return }
        (status.upstream, status.ahead, status.behind) = ("\(remote.name)/\(branch)", distance[0], distance[1])
    }

    /// Git tells a new folder as one entry. A few files in it are shown one by one. Repositories in there are no work in
    /// this one, such as the folders that an agent makes for its branches.
    private mutating func expandFolders(of folder: GitFolder, with git: GitProgram) async {
        let folders = Set(status.changes.filter { $0.kind == .untracked && $0.isFolder }.map(\.path))
        guard !folders.isEmpty, let output = await git.answer(
            ["ls-files", "--others", "--exclude-standard", "-z"], in: folder.root
        ) else { return }
        var inside: [String: [String]] = [:]
        for file in output.split(separator: "\0") {
            let ends = file.indices.lazy.filter { file[$0] == "/" }
            guard let place = ends.map({ String(file[...$0]) }).first(where: folders.contains) else { continue }
            inside[place, default: []] += file.hasSuffix("/") ? [] : [String(file)]
        }
        status.changes = status.changes.flatMap { change in
            guard folders.contains(change.path), let files = inside[change.path] else { return [change] }
            return files.count > Self.mostNewFiles ? [change] : files.map { GitChange(path: $0, unstaged: .untracked) }
        }
        .sorted { $0.path < $1.path }
    }

    // MARK: - What it means

    /// The branch, also while it is rebased, or the short commit where there is none.
    var headName: String { rebasedBranch ?? status.headName }

    /// The other side of the branch, or the usual one.
    var remote: GitRemote? { config.remote(of: status.branch) }

    /// The name of the branch on the other side, which can be another one there.
    var remoteBranch: String? {
        guard let upstream = status.upstream, let remote,
              upstream.hasPrefix(remote.name + "/") else { return nil }
        return String(upstream.dropFirst(remote.name.count + 1))
    }

    var isOnDefaultBranch: Bool { status.branch != nil && status.branch == defaultBranch }

    /// Whether the last commit is only on this Mac, so that changing it disturbs nobody.
    var canChangeLastCommit: Bool {
        guard status.commit != nil, operation == nil else { return false }
        return remote == nil || (status.upstream == nil || status.isUpstreamGone ? !isMerged : status.ahead > 0)
    }

    /// The next thing that brings both sides together.
    enum Step: Equatable, Sendable {
        /// The repository is only on this Mac.
        case create
        /// The branch is only on this Mac.
        case publish
        /// The branch was there, and someone deleted it, mostly after a merge.
        case finish
        case pull(Int), push(Int)
        case sync(behind: Int, ahead: Int)
        /// Both sides are the same as far as this Mac knows.
        case fetch
        /// Git stopped in the middle, or there is no branch to work with.
        case none
    }

    var step: Step {
        guard operation == nil else { return .none }
        guard remote != nil else { return .create }
        guard status.branch != nil, status.commit != nil else { return status.commit == nil ? .none : .fetch }
        // Nobody leaves the default branch behind, so without its other side it goes there again.
        if status.isUpstreamGone { return isOnDefaultBranch ? .publish : .finish }
        guard status.upstream != nil else { return .publish }
        return switch (status.behind, status.ahead) {
        case (0, 0): .fetch
        case let (behind, 0): .pull(behind)
        case let (0, ahead): .push(ahead)
        case let (behind, ahead): .sync(behind: behind, ahead: ahead)
        }
    }
}
