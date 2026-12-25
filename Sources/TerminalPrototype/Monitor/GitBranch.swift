import Foundation

enum GitBranch {
    /// The branch checked out in a folder or one of its parents, or the short commit when there is no branch.
    static func current(in directory: String) -> String? {
        var folder = URL(filePath: directory, directoryHint: .isDirectory).standardizedFileURL
        while true {
            if let head = head(of: folder.appending(path: ".git")) { return head }
            let parent = folder.deletingLastPathComponent()
            guard parent.path.count < folder.path.count else { return nil }
            folder = parent
        }
    }

    private static func head(of git: URL) -> String? {
        var folder = git
        // In a worktree or submodule ".git" is a file that names the real folder.
        if let link = try? String(contentsOf: git, encoding: .utf8), link.hasPrefix("gitdir: ") {
            let path = link.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
            folder = URL(filePath: path, relativeTo: git.deletingLastPathComponent())
        }
        guard let head = try? String(contentsOf: folder.appending(path: "HEAD"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        let branch = "ref: refs/heads/"
        return head.hasPrefix(branch) ? String(head.dropFirst(branch.count)) : String(head.prefix(7))
    }
}
