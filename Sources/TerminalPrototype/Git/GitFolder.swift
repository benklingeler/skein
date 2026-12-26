import Foundation

/// A repository on this Mac: its top folder, and where git keeps its data.
nonisolated struct GitFolder: Hashable, Sendable {
    let root: String
    /// The folder ".git", or the one that a file of this name leads to in a worktree or a submodule.
    let git: String
    /// What all worktrees of the repository share, such as the branches.
    let common: String

    /// When the other side was asked last for new commits.
    var lastFetch: Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: git + "/FETCH_HEAD")
        return attributes?[.modificationDate] as? Date
    }
}

nonisolated extension GitFolder {
    /// The home folder and the ones above it hold everything, so none of them is a project.
    static func canBeCreated(
        in folder: String, home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        let place = folder.onDisk
        return !place.isEmpty && !(home.onDisk + "/").hasPrefix(place == "/" ? "/" : place + "/")
    }

    /// The repository that a folder belongs to. In a repository inside another one, the inner one counts.
    static func find(around folder: String) -> GitFolder? {
        guard folder.hasPrefix("/") else { return nil }
        var folder = URL(filePath: folder.onDisk, directoryHint: .isDirectory)
        while true {
            if let found = GitFolder(root: folder.path) { return found }
            let parent = folder.deletingLastPathComponent()
            guard parent.path.count < folder.path.count else { return nil }
            folder = parent
        }
    }

    /// Nil if this folder is not the top of a repository.
    init?(root: String) {
        func text(_ file: String) -> String? {
            (try? String(contentsOfFile: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func resolve(_ path: String, in folder: String) -> String {
            URL(filePath: path, relativeTo: URL(filePath: folder, directoryHint: .isDirectory)).standardized.path.onDisk
        }
        let link = (root as NSString).appendingPathComponent(".git")
        let git = if let text = text(link), text.hasPrefix("gitdir: ") {
            resolve(String(text.dropFirst("gitdir: ".count)), in: root)
        } else {
            link
        }
        guard FileManager.default.fileExists(atPath: git + "/HEAD") else { return nil }
        self.init(root: root, git: git, common: text(git + "/commondir").map { resolve($0, in: git) } ?? git)
    }
}
