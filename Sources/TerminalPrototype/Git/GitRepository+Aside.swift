import Foundation

/// Changes that are set aside and come back: because the user wants it, or because they are in the way of something.
extension GitRepository {
    @discardableResult
    func setAside(_ title: String = "") -> Task<Bool, Never> {
        run(.settingAside) { git in
            let stash = try await git.setAside(title)
            return GitNotice(text: stash == nil ? "There was nothing to set aside" : "Your changes are set aside")
        }
    }

    func stashes() async -> [GitStash] {
        guard let program = service.program else { return [] }
        return await GitStash.list(program.answer(GitStash.arguments, in: folder.root) ?? "")
    }

    @discardableResult
    func bringBack(_ stash: GitStash, replacing: Bool = false) -> Task<Bool, Never> {
        run(.bringingBack, remedies: { [self] failure in
            guard case .filesThere = failure.reason, !replacing else { return [] }
            return [GitTrouble.Remedy(
                title: "Replace", help: "Puts the ones that are in the folder now in the Trash."
            ) { self.bringBack(stash, replacing: true) }]
        }) { [self] git in
            let trashed = try await makeRoom(for: stash, replacing: replacing, git)
            do {
                try await git.bringBack(stash.commit)
            } catch {
                // With a conflict, everything else is back.
                if !GitFailure(error).isConflict { putBack(trashed) }
                throw error
            }
            return GitNotice(text: "Your changes are back")
        }
    }

    /// Git brings nothing back over a new file with the same name, and stops halfway then.
    private func makeRoom(for stash: GitStash, replacing: Bool, _ git: GitShell) async throws -> Trashed {
        let new = await git.newFiles(in: stash.commit).filter { name, _ in
            FileManager.default.fileExists(atPath: folder.root + "/" + name)
        }
        guard !new.isEmpty else { return [] }
        let names = new.keys.sorted()
        if !replacing {
            var others: [String] = []
            for name in names where await git.answer("hash-object", "--", name)?.trimmed != new[name] { others.append(name) }
            guard others.isEmpty else { throw GitFailure(.filesThere(others), said: others.joined(separator: "\n")) }
        }
        return try trash(names)
    }

    @discardableResult
    func drop(_ stash: GitStash) -> Task<Bool, Never> {
        run(.discarding) { [self] git in
            try await git("stash", "drop", "--quiet", git.name(of: stash.commit))
            return GitNotice(text: "\(stash.title) is deleted") { [self] in
                run(.undoing) { git in
                    try await git("stash", "store", "--message", stash.title, stash.commit)
                    return nil
                }
            }
        }
    }

    // MARK: - In the way

    /// Offers to go on without the changes that are in the way.
    func remedies(for failure: GitFailure, isAside: Bool, again: @escaping () -> Void) -> [GitTrouble.Remedy] {
        guard failure.reason == .changesInTheWay, !isAside else { return [] }
        return [GitTrouble.Remedy(
            title: "Set Aside and Go On", help: "Puts your changes away, goes on, and brings them back after.", act: again
        )]
    }

    /// Runs something with a clean folder, such as a switch to another branch. The changes come back after, also when it
    /// did not work. A merge that stops with conflicts gets them, so that git brings them back when it ends.
    func withChangesAside(_ git: GitShell, meeting other: String, _ work: () async throws -> Void) async throws {
        let adopted = try await git.adoptNewFiles(of: other)
        guard let stash = try await git.setAside("Set aside by Skein") else { return try await work() }
        do {
            try await work()
        } catch {
            switch GitOperation(in: folder) {
            case nil:
                // The folder is as it was before, so they fit.
                try? await git.bringBack(stash)
                try? await git.run(["reset", "--quiet"], files: adopted)
            case .merge?:
                try await git("update-ref", "MERGE_AUTOSTASH", stash)
                try await git("stash", "drop", "--quiet", git.name(of: stash))
            case .rebase?, .cherryPick?, .revert?:
                break
            }
            throw error
        }
        try await git.bringBack(stash)
    }

    /// Runs a step at whose end git brings changes back by itself. Git says that all went well even if they did not fit
    /// any more. They are in the list then.
    func lettingChangesBack(_ git: GitShell, _ step: () async throws -> Void) async throws {
        let before = await git.lastStash()
        try await step()
        guard GitOperation(in: folder) == nil, let stash = await git.lastStash(), stash != before,
              await git.answer("stash", "list", "--max-count=1", "--format=%gs")?.trimmed == GitStash.automatic else { return }
        guard try await git.conflicts().isEmpty else { throw GitFailure(.changesConflict) }
        try await git.bringBack(stash)
    }
}

nonisolated extension GitShell {
    /// Returns what names the changes in the list, or nil if there was nothing to set aside.
    func setAside(_ title: String = "") async throws -> String? {
        // Git refuses it for a new file that it only knows by name.
        try await run(["reset", "--quiet"], files: names("diff", "--name-only", "--diff-filter=A", "-z"))
        let before = await lastStash()
        try await run(["stash", "push", "--include-untracked"] + (title.isEmpty ? [] : ["--message", title]))
        let stash = await lastStash()
        return stash == before ? nil : stash
    }

    func bringBack(_ stash: String) async throws {
        let name = try await name(of: stash)
        do {
            do {
                try await self("stash", "pop", "--index", name)
            } catch let failure as GitFailure where failure.reason == .other {
                // What was chosen does not fit any more, but the changes themselves can.
                try await self("-c", "stash.index=false", "stash", "pop", name)
            }
        } catch let failure as GitFailure where failure.said.contains("CONFLICT (") {
            throw GitFailure(.changesConflict, said: failure.said)
        }
    }

    func lastStash() async -> String? { await answer("rev-parse", "--verify", "--quiet", "refs/stash")?.trimmed }

    /// Its place in the list, by which git takes it.
    func name(of stash: String) async throws -> String {
        let commits = try await self("stash", "list", "--format=%H").split(separator: "\n")
        guard let index = commits.firstIndex(where: { $0 == stash }) else { throw GitFailure(.other, said: "It is gone") }
        return "stash@{\(index)}"
    }

    /// The new files that were set aside, each with what names its content. Git keeps them in a commit of their own.
    func newFiles(in stash: String) async -> [String: String] {
        let entries = await answer("ls-tree", "-r", "-z", "\(stash)^3")?.split(separator: "\0") ?? []
        return entries.reduce(into: [:]) { files, entry in
            // "100644 blob 1a2b3c<tab>notes.txt"
            let parts = entry.split(separator: "\t", maxSplits: 1)
            if parts.count == 2 { files[String(parts[1])] = parts[0].split(separator: " ").last.map(String.init) }
        }
    }

    /// Takes the new files here that another commit has too, and returns them. When they come back next to the ones of
    /// that commit, a difference is a conflict like any other. Git would refuse one that it does not know.
    func adoptNewFiles(of commit: String) async throws -> [String] {
        let theirs = try await Set(names("diff", "--name-only", "--no-renames", "-z", "HEAD", commit))
        let new = try await names("ls-files", "--others", "--exclude-standard", "-z").filter(theirs.contains)
        try await run(["add"], files: new)
        return new
    }

    /// The changes in files that another branch changed too since both parted.
    func shared(_ changes: [GitChange], with other: String) async -> [GitChange] {
        guard !changes.isEmpty else { return [] }
        let theirs = await Set((try? names("diff", "--name-only", "--no-renames", "-z", "HEAD...\(other)")) ?? [])
        return changes.filter { change in
            change.isFolder ? theirs.contains { $0.hasPrefix(change.path) } : change.paths.contains(where: theirs.contains)
        }
    }

    enum Version: Character {
        case base = "1", ours = "2", theirs = "3"
    }

    /// The files with a conflict, each with the versions that git has. One that a side deleted is missing there.
    func conflicts() async throws -> [String: Set<Version>] {
        try await names("ls-files", "--unmerged", "-z").reduce(into: [:]) { files, entry in
            // "100644 1a2b3c 2<tab>notes.txt"
            let parts = entry.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let version = parts[0].last.flatMap(Version.init) else { return }
            files[String(parts[1]), default: []].insert(version)
        }
    }

    /// What a command prints that ends each name with a zero byte.
    func names(_ arguments: String...) async throws -> [String] {
        try await run(arguments).split(separator: "\0").map(String.init)
    }
}
