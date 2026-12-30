import Foundation

/// The state of a repository, as "git status" tells it.
nonisolated struct GitStatus: Equatable, Sendable {
    static let arguments = ["--no-optional-locks", "status", "--porcelain=v2", "--branch", "--show-stash", "-z"]

    /// Nil while a commit without a branch is checked out.
    var branch: String?
    /// Nil before the first commit.
    var commit: String?
    /// The branch on the other side, such as "origin/main".
    var upstream: String?
    /// Whether the other side no longer has that branch.
    var isUpstreamGone = false
    var ahead = 0
    var behind = 0
    var stashes = 0
    var changes: [GitChange] = []

    init() {}

    init(_ output: String) {
        var entries = output.split(separator: "\0", omittingEmptySubsequences: true)[...]
        while let entry = entries.popFirst() {
            if entry.hasPrefix("# ") {
                readHeader(entry.dropFirst(2))
            } else {
                // The old name of a renamed file is an entry of its own.
                let oldPath = entry.hasPrefix("2 ") ? entries.popFirst().map(String.init) : nil
                guard var change = GitChange(entry) else { continue }
                change.oldPath = oldPath
                changes.append(change)
            }
        }
        // A file that git shall forget, but that stays in the folder, has a second entry as a new one.
        let known = Set(changes.filter { $0.kind != .untracked }.map(\.path))
        changes.removeAll { $0.kind == .untracked && known.contains($0.path) }
        // Git puts new files at the end. In this order, a file keeps its place when the user chooses it.
        changes.sort { $0.path < $1.path }
        isUpstreamGone = upstream != nil && commit != nil && !hasDistance
    }

    private var hasDistance = false

    private mutating func readHeader(_ header: Substring) {
        let words = header.split(separator: " ", maxSplits: 1)
        guard words.count == 2 else { return }
        let value = String(words[1])
        switch words[0] {
        case "branch.oid": commit = value == "(initial)" ? nil : value
        case "branch.head": branch = value == "(detached)" ? nil : value
        case "branch.upstream": upstream = value
        case "branch.ab":
            let numbers = value.split(separator: " ").compactMap { Int($0) }
            guard numbers.count == 2 else { return }
            (ahead, behind, hasDistance) = (numbers[0], -numbers[1], true)
        case "stash": stashes = Int(value) ?? 0
        default: break
        }
    }

    var conflicts: [GitChange] { changes.filter(\.isConflict) }
    var staged: [GitChange] { changes.filter { $0.staged != nil } }

    /// The branch, or the short commit where there is none.
    var headName: String { branch ?? commit.map { String($0.prefix(7)) } ?? "" }
}

/// One file that differs from the last commit.
nonisolated struct GitChange: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case added = "A", modified = "M", deleted = "D", renamed = "R", copied = "C", typeChanged = "T"
        case untracked = "?", conflict = "U"
    }

    let path: String
    var oldPath: String?
    /// What the next commit takes.
    var staged: Kind?
    /// What it leaves out.
    var unstaged: Kind?
    /// Whether it is another repository in this one, of which a commit keeps only where it stands.
    var isSubmodule = false
    /// Whether one side of a conflict deleted the file, so that git could put no marks into it.
    var isDeletedOnOneSide = false

    var id: String { path }
    /// A renamed file has two. The one that a file was copied from is no part of the change.
    var paths: [String] { [path, staged == .copied ? nil : oldPath].compactMap(\.self) }

    init(path: String, oldPath: String? = nil, staged: Kind? = nil, unstaged: Kind? = nil) {
        self.path = path
        self.oldPath = oldPath
        self.staged = staged
        self.unstaged = unstaged
    }

    /// Reads one entry of the status, such as "1 .M N... 100644 100644 100644 1a2b3c 1a2b3c README.md". Nil also for a
    /// submodule where only its own files changed: a commit here cannot take them.
    init?(_ entry: Substring) {
        // Before the path stand this many fields. A path can have spaces.
        guard let type = entry.first, let fields = ["1": 8, "2": 9, "u": 10, "?": 1][type] else { return nil }
        let words = entry.split(separator: " ", maxSplits: fields, omittingEmptySubsequences: false)
        guard words.count == fields + 1 else { return nil }
        let path = String(words[fields])
        switch type {
        case "?": self.init(path: path, unstaged: .untracked)
        case "u":
            self.init(path: path, unstaged: .conflict)
            isDeletedOnOneSide = !["UU", "AA"].contains(words[1])
        default:
            let states = words[1].map { Kind(rawValue: String($0)) }
            guard states.count == 2 else { return nil }
            // "S.M." has changed files inside, "SC.." stands at another commit.
            let isInside = words[2].hasPrefix("S.") && states[1] == .modified
            if isInside, states[0] == nil { return nil }
            self.init(path: path, staged: states[0], unstaged: isInside ? nil : states[1])
            isSubmodule = words[2].hasPrefix("S")
        }
    }

    var isConflict: Bool { unstaged == .conflict }
    /// Git tells a new folder as one entry.
    var isFolder: Bool { path.hasSuffix("/") }
    /// Whether the next commit takes only a part of it.
    var isPartlyStaged: Bool { staged != nil && unstaged != nil }

    /// What happened to the file since the last commit.
    var kind: Kind {
        switch (staged, unstaged) {
        case (_, .conflict?): .conflict
        case (.added?, .deleted?): .deleted
        case let (staged?, _): staged
        case let (nil, unstaged?): unstaged
        case (nil, nil): .modified
        }
    }

    /// Whether the last commit does not have it.
    var isNew: Bool { [.untracked, .added].contains(kind) }

    var name: String { (path as NSString).lastPathComponent }
    /// Empty for a file at the top of the repository.
    var folder: String { (path as NSString).deletingLastPathComponent }
}

/// Something that git stopped in the middle of. It has to be finished or taken back.
nonisolated enum GitOperation: Equatable, Sendable {
    case merge, cherryPick, revert
    case rebase(step: Int, total: Int)

    /// Looks for the files that git keeps while it goes on.
    init?(in folder: GitFolder) {
        func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.git + "/" + name) }
        func number(_ name: String) -> Int {
            (try? String(contentsOfFile: folder.git + "/" + name, encoding: .utf8))
                .flatMap { Int($0.trimmed) } ?? 0
        }
        if exists("rebase-merge") {
            self = .rebase(step: number("rebase-merge/msgnum"), total: number("rebase-merge/end"))
        } else if exists("rebase-apply") {
            self = .rebase(step: number("rebase-apply/next"), total: number("rebase-apply/last"))
        } else if exists("MERGE_HEAD") {
            self = .merge
        } else if exists("CHERRY_PICK_HEAD") {
            self = .cherryPick
        } else if exists("REVERT_HEAD") {
            self = .revert
        } else {
            return nil
        }
    }

    /// Whether git put changes away for it, and brings them back at the end.
    static func hasChangesAside(in folder: GitFolder) -> Bool {
        ["rebase-merge/autostash", "rebase-apply/autostash", "MERGE_AUTOSTASH"].contains {
            FileManager.default.fileExists(atPath: folder.git + "/" + $0)
        }
    }

    /// The git command that goes on or takes it back.
    var command: String {
        switch self {
        case .merge: "merge"
        case .cherryPick: "cherry-pick"
        case .revert: "revert"
        case .rebase: "rebase"
        }
    }

    /// Goes before that command. When changes come back after a rebase, the chosen ones are chosen again. After a merge,
    /// git would leave a second copy of them in the list.
    var options: [String] {
        if case .rebase = self { ["-c", "stash.index=true"] } else { ["-c", "stash.index=false"] }
    }

    var title: String {
        switch self {
        case .merge: "Merging"
        case .cherryPick: "Taking over a commit"
        case .revert: "Taking back a commit"
        case let .rebase(step, total): total > 1 ? "Rebasing, commit \(step) of \(total)" : "Rebasing"
        }
    }
}
