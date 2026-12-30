import Foundation

/// The changed files and the commits made of them.
extension GitRepository {
    // MARK: - Next commit

    /// Whether the next commit takes a file. With nothing chosen, it takes all.
    @discardableResult
    func include(_ changes: [GitChange], _ isIncluded: Bool) -> Task<Bool, Never> {
        run(.choosing, isQuick: true) { [self] git in
            guard isIncluded else {
                try await Self.leaveOut(changes, of: status, git)
                return nil
            }
            do {
                try await git.run(["add", "--all"], files: changes.map(\.path))
            } catch let failure as GitFailure where failure.said.contains("did not match any files") {
                // Another program took one of them away since the last look. Git then adds none of the others either.
                let left = try await Self.current(changes, in: git.state().status)
                try await git.run(["add", "--all"], files: left.map(\.path))
            }
            return nil
        }
    }

    private static func leaveOut(_ changes: [GitChange], of status: GitStatus, _ git: GitShell) async throws {
        try await git.run(status.commit == nil ? forget : ["reset", "--quiet"], files: changes.flatMap(\.paths))
    }

    /// Before the first commit, a file that is left out is one that git does not know. It stays in the folder.
    private static let forget = ["rm", "--quiet", "--cached", "--force", "-r", "--ignore-unmatch"]

    /// The changes that someone saw, as they are now. What was committed since is not among them.
    private static func current(_ seen: [GitChange], in now: GitStatus) -> [GitChange] {
        let (paths, folders) = (Set(seen.map(\.path)), seen.filter(\.isFolder).map(\.path))
        let oldPaths = Set(seen.compactMap { $0.staged == .copied ? nil : $0.oldPath })
        return now.changes.filter { change in
            paths.contains(change.path) || folders.contains { change.path.hasPrefix($0) }
                // Git can tell a renamed file as a new and a deleted one.
                || change.kind == .deleted && oldPaths.contains(change.path)
        }
    }

    /// Commits the files that the user saw as chosen. If none are given, it takes what git has chosen, or all.
    @discardableResult
    func commit(_ message: String, files: [GitChange]? = nil) -> Task<Bool, Never> {
        run(.committing) { [self] git in
            let count = try await Self.choose(files, git)
            try await git("commit", "--quiet", "--file=-", input: message)
            forgetDraft(message)
            let made = try await git.base()
            return GitNotice(text: "Committed \(Self.count(count, "file"))") { [weak self] in
                // The second press of a double click would only say that there is nothing left to undo.
                if let self, activity != .undoing { undoCommit(made) }
            }
        }
    }

    /// Hooks can take a while before a commit, and someone can begin the next message then.
    private func forgetDraft(_ message: String) {
        if draft.trimmed == message.trimmed { draft = "" }
    }

    @discardableResult
    func commitAndSync(_ message: String, files: [GitChange]? = nil) -> Task<Bool, Never> {
        commit(message, files: files).then { self.sync() }
    }

    /// What an agent wrote or chose a moment ago stays out. Returns how many files the commit takes.
    private static func choose(_ files: [GitChange]?, _ git: GitShell) async throws -> Int {
        let now = try await git.state().status
        // A file with a conflict would lose the marks that show it.
        guard now.conflicts.isEmpty else { throw GitFailure(.conflicts) }
        if let files {
            let seen = current(files, in: now)
            let paths = Set(seen.map(\.path))
            try await leaveOut(now.staged.filter { !paths.contains($0.path) }, of: now, git)
            try await git.run(["add", "--all"], files: seen.filter { $0.staged == nil }.map(\.path))
        } else if now.staged.isEmpty {
            try await git.run(["add", "--all"], files: now.changes.map(\.path))
        }
        return try await git("diff", "--cached", "--name-only", "--find-renames", "-z").split(separator: "\0").count
    }

    /// Adds files to the last commit, chosen as for a new one. An empty message keeps the old one.
    @discardableResult
    func amend(_ message: String, files: [GitChange]? = nil) -> Task<Bool, Never> {
        let last = status.commit
        return run(.committing) { [self] git in
            if let reason = try await reasonToKeep(last, git) {
                return GitNotice(text: "Nothing was added, because \(reason)")
            }
            _ = try await Self.choose(files, git)
            if message.isEmpty {
                try await git("commit", "--quiet", "--amend", "--no-edit")
            } else {
                try await git("commit", "--quiet", "--amend", "--file=-", input: message)
            }
            forgetDraft(message)
            return GitNotice(text: "Added to the last commit")
        }
    }

    /// Someone can go on in the terminal after the user looked, and a second click would mean the commit before.
    private func reasonToKeep(_ commit: String?, _ git: GitShell) async throws -> String? {
        let now = try await git.state()
        if now.status.commit != commit { return "the commit is not the last one any more" }
        if now.operation != nil { return "git is in the middle of something else" }
        return now.canChangeLastCommit ? nil : "the commit is on \(hostName) by now"
    }

    /// Takes back the last commit, or the given one if it still is the last. Its changes stay, chosen for the next one,
    /// and so does its message.
    @discardableResult
    func undoCommit(_ commit: String? = nil) -> Task<Bool, Never> {
        let last = commit ?? status.commit
        return run(.undoing) { [self] git in
            if let reason = try await reasonToKeep(last, git) {
                return GitNotice(text: "Nothing was undone, because \(reason)")
            }
            let message = try await git("log", "--max-count=1", "--format=%B")
            if await git.answer("rev-parse", "--verify", "--quiet", "HEAD~1") != nil {
                try await git("reset", "--soft", "HEAD~1")
            } else {
                try await git("update-ref", "-d", "HEAD")
            }
            if draft.isEmpty { draft = message.trimmed }
            return GitNotice(text: "The last commit is undone, its changes are here")
        }
    }

    /// Adds a commit that takes back an older one.
    @discardableResult
    func revert(_ commit: GitCommit) -> Task<Bool, Never> {
        run(.reverting) { git in
            let parent = commit.parents.count > 1 ? ["--mainline", "1"] : []
            try await git.run(["revert", "--no-edit"] + parent + [commit.hash])
            return GitNotice(text: "A new commit takes back \(commit.shortHash)")
        }
    }

    /// Who the commits are from, in this repository or in all.
    @discardableResult
    func setIdentity(_ identity: GitIdentity, everywhere: Bool = false) -> Task<Bool, Never> {
        run(.choosing, isQuick: true) { git in
            let place = everywhere ? "--global" : "--local"
            try await git("config", place, "user.name", identity.name)
            try await git("config", place, "user.email", identity.email)
            return nil
        }
    }

    // MARK: - Discard

    /// Puts files back to the last commit. What was in them goes to the Trash first. A repository inside this one has
    /// its own changes, and they stay.
    @discardableResult
    func discard(_ changes: [GitChange]) -> Task<Bool, Never> {
        run(.discarding) { [self] git in
            let now = try await git.state().status
            let changes = Self.current(changes, in: now).filter { !$0.isSubmodule }
            guard !changes.isEmpty else { return GitNotice(text: "There was nothing to discard any more") }
            let trashed = try trash(changes.flatMap(\.paths))
            do {
                try await git.run(
                    now.commit == nil ? Self.forget : ["restore", "--quiet", "--source=HEAD", "--staged", "--worktree"],
                    files: changes.filter { $0.kind != .untracked }.flatMap(\.paths)
                )
            } catch {
                putBack(trashed)
                throw error
            }
            let place = changes.allSatisfy(\.isNew) ? "in the Trash" : "back to the last commit"
            return GitNotice(text: changes.count == 1 ? "\(changes[0].name) is \(place)" : "\(changes.count) files are \(place)")
        }
    }

    typealias Trashed = [(file: URL, place: URL)]

    /// Moves files to the Trash, all or none.
    func trash(_ paths: [String]) throws -> Trashed {
        let root = URL(filePath: folder.root, directoryHint: .isDirectory)
        var trashed: Trashed = []
        for path in paths {
            let file = root.appending(path: path)
            // Also finds a link that leads nowhere.
            guard (try? FileManager.default.attributesOfItem(atPath: file.path)) != nil else { continue }
            do {
                if let place = try service.trash(file) { trashed.append((file, place)) }
            } catch {
                putBack(trashed)
                throw GitFailure(.other, said: "The Trash did not take \(path): \(error.localizedDescription)")
            }
        }
        return trashed
    }

    /// For when the step that needed the room did not work.
    func putBack(_ trashed: Trashed) {
        for (file, place) in trashed { try? FileManager.default.moveItem(at: place, to: file) }
    }

    /// Git leaves the files alone from now on, also the ones that are already chosen for the next commit.
    @discardableResult
    func ignore(_ changes: [GitChange]) -> Task<Bool, Never> {
        run(.choosing, isQuick: true) { [self] git in
            try GitIgnore.add(changes.map { GitIgnore.pattern(for: $0.path) }, in: folder.root)
            let now = try await git.state().status
            try await Self.leaveOut(Self.current(changes, in: now).filter { $0.staged != nil }, of: now, git)
            return GitNotice(text: "Added to \(GitIgnore.file)")
        }
    }

    // MARK: - Conflicts

    enum Side {
        case mine, theirs
        /// The file as it is now, after someone wrote it right.
        case both
    }

    /// Whether a file still has the marks that git puts around a conflict.
    func hasMarks(_ change: GitChange) -> Bool { firstMark(in: change) != nil }

    /// Whether someone took the marks out by hand. In a picture, or where one side deleted the file, there never were any.
    func isWrittenByHand(_ change: GitChange) -> Bool {
        guard !change.isDeletedOnOneSide,
              let handle = FileHandle(forReadingAtPath: folder.root + "/" + change.path) else { return false }
        defer { try? handle.close() }
        // Git takes a file with a zero byte near its start for no text.
        guard let start = try? handle.read(upToCount: 8000) ?? Data(), !start.contains(0) else { return false }
        return !hasMarks(change)
    }

    /// The line with the first of them.
    func firstMark(in change: GitChange) -> Int? {
        let file = URL(filePath: folder.root).appending(path: change.path)
        // An old text file can have another encoding, and the marks are the same in all of them.
        guard let data = try? Data(contentsOf: file) else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.contains(where: { $0.hasPrefix(">>>>>>> ") }) else { return nil }
        return lines.firstIndex { $0.hasPrefix("<<<<<<< ") }.map { $0 + 1 }
    }

    @discardableResult
    func resolve(_ changes: [GitChange], with side: Side) -> Task<Bool, Never> {
        run(.resolving) { [self] git in
            // One that is resolved by now has no versions left to choose from.
            let versions = try await git.conflicts()
            let paths = changes.map(\.path).filter { versions[$0] != nil }
            guard side != .both else {
                try await git.run(["add", "--all"], files: paths)
                return nil
            }
            let isOurs = (side == .mine) != sidesAreTurned
            let there = paths.filter { versions[$0]?.contains(isOurs ? .ours : .theirs) == true }
            try await git.run(["checkout", "--quiet", isOurs ? "--ours" : "--theirs"], files: there)
            try await git.run(["add", "--all"], files: there)
            // That side deleted the others.
            try await git.run(["rm", "--quiet"], files: paths.filter { !there.contains($0) })
            return nil
        }
    }

    /// To git, "ours" is what something new is put on. During a rebase, those are the commits of the others. When changes
    /// come back that were set aside, it is what is in the folder by then.
    private var sidesAreTurned: Bool {
        switch GitOperation(in: folder) {
        case .rebase?: true
        case .merge?, .cherryPick?, .revert?: false
        // Git keeps a message if it merged or took over a commit without making one of its own.
        case nil: !FileManager.default.fileExists(atPath: folder.git + "/MERGE_MSG")
        }
    }

    /// Goes on after all conflicts are resolved.
    @discardableResult
    func continueOperation() -> Task<Bool, Never> {
        run(.continuing) { [self] git in
            guard let operation = GitOperation(in: folder) else { return nil }
            let command = operation == .merge ? ["commit", "--quiet", "--no-edit"] : [operation.command, "--continue"]
            try await lettingChangesBack(git) { try await git.run(operation.options + command) }
            return GitOperation(in: folder) == nil ? GitNotice(text: "Done, there are no conflicts left") : nil
        }
    }

    @discardableResult
    func skipCommit() -> Task<Bool, Never> {
        run(.continuing) { [self] git in
            guard let operation = GitOperation(in: folder), operation != .merge else { return nil }
            try await lettingChangesBack(git) { try await git.run(operation.options + [operation.command, "--skip"]) }
            return nil
        }
    }

    /// Goes back to how it was before.
    @discardableResult
    func abortOperation() -> Task<Bool, Never> {
        run(.aborting) { [self] git in
            guard let operation = GitOperation(in: folder) else { return nil }
            try await lettingChangesBack(git) { try await git.run(operation.options + [operation.command, "--abort"]) }
            return GitNotice(text: "Everything is as it was before")
        }
    }

    // MARK: - Reading

    func diff(of change: GitChange) async -> GitDiff? {
        guard let program = service.program else { return nil }
        let shell = GitShell(program: program, folder: folder)
        if change.kind == .untracked {
            let file = URL(filePath: folder.root).appending(path: change.path)
            return await Self.read(newFile: file)
        }
        guard let base = try? await shell.base() else { return nil }
        return await diff([base], [change.oldPath, change.path].compactMap(\.self))
    }

    func diff(of change: GitChange, in commit: GitCommit) async -> GitDiff? {
        guard let base = await base(of: commit) else { return nil }
        return await diff([base, commit.hash], [change.oldPath, change.path].compactMap(\.self))
    }

    private func diff(_ commits: [String], _ paths: [String]) async -> GitDiff? {
        guard let program = service.program, let output = await program.answer(
            ["--literal-pathspecs", "diff", "--no-color", "--no-ext-diff", "--find-renames"] + commits + ["--"] + paths,
            in: folder.root
        ) else { return nil }
        return await Self.read(output)
    }

    @concurrent
    private static func read(_ output: String) async -> GitDiff { GitDiff(output) }

    @concurrent
    private static func read(newFile file: URL) async -> GitDiff? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 2_000_000)).map { GitDiff(newFile: $0) }
    }

    /// The commit before it, or an empty folder for the first one.
    private func base(of commit: GitCommit) async -> String? {
        if let parent = commit.parents.first { return parent }
        guard let program = service.program else { return nil }
        return try? await GitShell(program: program, folder: folder).emptyTree()
    }

    func history(_ count: Int = 100) async -> [GitCommit] {
        guard let program = service.program, status.commit != nil else { return [] }
        return await GitCommit.list(
            program.answer(GitCommit.arguments + ["--max-count=\(count)", "HEAD"], in: folder.root) ?? ""
        )
    }

    /// The commits that no remote has yet.
    func unpushed() async -> Set<String> {
        guard let program = service.program, state.remote != nil, status.commit != nil else { return [] }
        let output = await program.answer(["rev-list", "--max-count=1000", "HEAD", "--not", "--remotes"], in: folder.root)
        return Set(output?.split(separator: "\n").map(String.init) ?? [])
    }

    /// The files that a commit changed, compared with the one before it.
    func files(in commit: GitCommit) async -> [GitChange] {
        guard let program = service.program, let base = await base(of: commit) else { return [] }
        let output = await program.answer(
            ["diff", "--name-status", "--find-renames", "-z", base, commit.hash], in: folder.root
        )
        var fields = (output ?? "").split(separator: "\0").map(String.init)[...]
        var changes: [GitChange] = []
        while let state = fields.popFirst(), let path = fields.popFirst() {
            guard let kind = GitChange.Kind(rawValue: String(state.prefix(1))) else { continue }
            let hasTwoNames = kind == .renamed || kind == .copied
            guard let new = hasTwoNames ? fields.popFirst() : path else { break }
            changes.append(GitChange(path: new, oldPath: hasTwoNames ? path : nil, staged: kind))
        }
        return changes
    }
}
