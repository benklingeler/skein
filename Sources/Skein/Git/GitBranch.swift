import Foundation

/// A branch on this Mac, or one that a remote had when it was asked last.
nonisolated struct GitBranch: Identifiable, Equatable, Sendable {
    /// Such as "refs/heads/main".
    let reference: String
    let commit: String
    /// The branch on the other side, such as "origin/main".
    var upstream: String?
    var isUpstreamGone = false
    var ahead = 0
    var behind = 0
    let date: Date
    let subject: String
    var isCurrent = false
    /// The other folder that has it checked out.
    var worktree: String?

    static let arguments = [
        "for-each-ref", "--sort=-committerdate", "refs/heads", "refs/remotes",
        "--format=" + [
            "%(refname)", "%(objectname)", "%(upstream:short)", "%(upstream:track,nobracket)", "%(committerdate:unix)",
            "%(HEAD)", "%(worktreepath)", "%(symref)", "%(contents:subject)",
        ].joined(separator: "%00"),
    ]

    var id: String { reference }
    var isRemote: Bool { reference.hasPrefix("refs/remotes/") }

    /// Such as "main", or "origin/main" for one of a remote.
    var name: String { String(reference.split(separator: "/", maxSplits: 2).last ?? "") }
    /// Without the remote.
    var localName: String { isRemote ? String(name.drop { $0 != "/" }.dropFirst()) : name }
    var remote: String? { isRemote ? name.split(separator: "/").first.map(String.init) : nil }

    init(
        reference: String, commit: String = "", upstream: String? = nil, date: Date = .now, subject: String = "",
        isCurrent: Bool = false
    ) {
        self.reference = reference
        self.commit = commit
        self.upstream = upstream
        self.date = date
        self.subject = subject
        self.isCurrent = isCurrent
    }

    /// Reads what the command above prints for one branch.
    init?(_ line: Substring) {
        let fields = line.split(separator: "\0", maxSplits: 8, omittingEmptySubsequences: false).map(String.init)
        // "origin/HEAD" only points to another branch.
        guard fields.count == 9, fields[7].isEmpty, let seconds = TimeInterval(fields[4]) else { return nil }
        self.init(
            reference: fields[0], commit: fields[1], upstream: fields[2].isEmpty ? nil : fields[2],
            date: Date(timeIntervalSince1970: seconds), subject: fields[8], isCurrent: fields[5] == "*"
        )
        isUpstreamGone = fields[3] == "gone"
        ahead = fields[3].firstMatch(of: /ahead (\d+)/).flatMap { Int($0.1) } ?? 0
        behind = fields[3].firstMatch(of: /behind (\d+)/).flatMap { Int($0.1) } ?? 0
        worktree = fields[6].isEmpty || isCurrent ? nil : fields[6]
    }

    static func list(_ output: String) -> [GitBranch] {
        output.split(separator: "\n").compactMap { GitBranch($0) }
    }

    /// The branch checked out in a folder or one of its parents, or the short commit when there is no branch.
    static func current(in directory: String) -> String? {
        guard let folder = GitFolder.find(around: directory),
              let head = try? String(contentsOfFile: folder.git + "/HEAD", encoding: .utf8)
              .trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        let branch = "ref: refs/heads/"
        return head.hasPrefix(branch) ? String(head.dropFirst(branch.count)) : String(head.prefix(7))
    }

    /// What someone types as a name, in the form that git takes. Empty as long as nothing is left of it.
    static func name(from text: String) -> String {
        var name = text.replacing(/\s+/, with: "-")
            .replacing(/[~^:?*\[\]\\\x00-\x1F\x7F]|@\{/, with: "")
            .replacing(/\.\.+/, with: ".").replacing(/\/\/+/, with: "/")
        name = name.split(separator: "/", omittingEmptySubsequences: true).map { part in
            var part = String(part.drop { $0 == "." || $0 == "-" })
            while part.hasSuffix(".") || part.hasSuffix(".lock") { part.removeLast(part.hasSuffix(".lock") ? 5 : 1) }
            return part
        }
        .filter { !$0.isEmpty }.joined(separator: "/")
        return name == "@" || name == "HEAD" ? "" : name
    }
}
