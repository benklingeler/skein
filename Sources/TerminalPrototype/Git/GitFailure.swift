import Foundation
import SkeinLink

/// Why a git command did not work, in words that say what to do.
nonisolated struct GitFailure: Error, Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        case noConnection
        /// The host does not accept the SSH key of this Mac.
        case refusedKey
        /// The host wants a name and a password or token.
        case signedOut
        /// This Mac never connected to the host before, or its key changed.
        case unknownHost
        case notThere
        /// The other side has commits that this one does not.
        case behind
        case protected
        case conflicts
        /// Changes that were set aside came back to files that are different by now.
        case changesConflict
        /// Changed files are in the way of a pull or another branch.
        case changesInTheWay
        /// New files that were set aside have the names of these.
        case filesThere([String])
        /// So many commits would be on no branch any more.
        case looseCommits(Int)
        /// Such as "feature", where the new one is "feature/header".
        case nameInTheWay
        /// Another folder of the same repository has the branch.
        case usedElsewhere
        /// Someone committed on the branch after the user looked at it.
        case newCommits
        case locked
        case noIdentity
        case nothingToCommit
        case unmerged
        case foreignFolder
        case tooSlow
        /// Not git, but the web API of the host.
        case host(HostFailure)
        case other
    }

    let reason: Reason
    /// What git said, without its colors and empty lines.
    let said: String

    init(_ reason: Reason, said: String = "") {
        self.reason = reason
        self.said = said
    }

    init(_ error: any Error) {
        self = switch error {
        case let failure as GitFailure: failure
        case let failure as HostFailure: GitFailure(.host(failure))
        default: GitFailure(.other, said: error.localizedDescription)
        }
    }

    init(of result: LocalCommand.Result) {
        // Some commands explain a conflict in their normal output.
        let all = [result.errors, result.output].map(Self.readable).filter { !$0.isEmpty }.joined(separator: "\n")
        self.init(Self.reason(in: all), said: all)
    }

    /// A line that a progress bar wrote over counts only in its last state. The lines of ssh end with two characters,
    /// which Swift counts as one.
    static func readable(_ text: String) -> String {
        text.withoutEscapes.replacing("\r\n", with: "\n").split(separator: "\n").map { line in
            String(line.split(separator: "\r").last ?? "").trimmingCharacters(in: .whitespaces)
        }
        .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The first text that is found decides, so the exact ones stand first.
    private static let signs: [(text: String, reason: Reason)] = [
        ("index.lock", .locked),
        ("exists; cannot create 'refs/", .nameInTheWay),
        ("remove any old, conflicting branches", .nameInTheWay),
        ("cannot lock ref", .locked),
        ("used by worktree at", .usedElsewhere),
        ("checked out at", .usedElsewhere),
        ("could not restore untracked files from stash", .filesThere([])),
        ("Host key verification failed", .unknownHost),
        ("REMOTE HOST IDENTIFICATION HAS CHANGED", .unknownHost),
        ("Permission denied (publickey", .refusedKey),
        ("Could not resolve host", .noConnection),
        ("Network is unreachable", .noConnection),
        ("Network is down", .noConnection),
        ("No route to host", .noConnection),
        ("Operation timed out", .noConnection),
        ("Connection timed out", .noConnection),
        ("Connection refused", .noConnection),
        ("Connection reset", .noConnection),
        ("Failed to connect to", .noConnection),
        ("Connection closed by", .noConnection),
        ("could not read Username", .signedOut),
        ("could not read Password", .signedOut),
        ("Authentication failed", .signedOut),
        ("HTTP Basic: Access denied", .signedOut),
        ("Invalid username or", .signedOut),
        ("The requested URL returned error: 403", .signedOut),
        ("protected branch", .protected),
        ("Protected branch", .protected),
        ("GH006", .protected),
        ("GH013", .protected),
        ("pre-receive hook declined", .protected),
        ("Repository not found", .notThere),
        ("could not be found or you don't have permission", .notThere),
        ("does not appear to be a git repository", .notThere),
        ("repository not found", .notThere),
        ("No such remote", .notThere),
        ("(fetch first)", .behind),
        ("(non-fast-forward)", .behind),
        ("stale info", .behind),
        ("Not possible to fast-forward", .behind),
        ("CONFLICT (", .conflicts),
        ("Automatic merge failed", .conflicts),
        ("could not apply", .conflicts),
        ("you have unmerged files", .conflicts),
        ("unmerged files", .conflicts),
        (": needs merge", .conflicts),
        ("would be overwritten by", .changesInTheWay),
        ("You have unstaged changes", .changesInTheWay),
        ("Your index contains uncommitted changes", .changesInTheWay),
        ("Please commit your changes or stash them", .changesInTheWay),
        ("Please tell me who you are", .noIdentity),
        ("empty ident name", .noIdentity),
        ("unable to auto-detect email address", .noIdentity),
        ("no email was given", .noIdentity),
        ("nothing to commit", .nothingToCommit),
        ("no changes added to commit", .nothingToCommit),
        ("nothing added to commit", .nothingToCommit),
        ("is not fully merged", .unmerged),
        ("detected dubious ownership", .foreignFolder),
    ]

    /// Whether it can be over in a while without anything that the user does.
    var isPassing: Bool { [.noConnection, .tooSlow, .locked].contains(reason) }
    /// Whether files have two versions now, of which the user has to choose.
    var isConflict: Bool { [.conflicts, .changesConflict].contains(reason) }

    static func reason(in text: String) -> Reason {
        signs.first { text.contains($0.text) }?.reason ?? .other
    }

    /// What happened, on one line.
    func title(host: String = "the host") -> String {
        switch reason {
        case .noConnection: "No connection to \(host)"
        case .refusedKey: "\(host) does not accept the SSH key of this Mac"
        case .signedOut: "\(host) wants you to sign in"
        case .unknownHost: "This Mac does not know \(host) yet"
        case .notThere: "The repository is not there"
        case .behind: "\(host) has commits that you do not have yet"
        case .protected: "This branch is protected"
        case .conflicts: "Some files have conflicts"
        case .changesConflict: "Your changes conflict with the files here"
        case .changesInTheWay: "Your changes are in the way"
        case let .filesThere(names):
            names.count == 1 ? "\(names[0]) is there already" : "Files with the same names are there already"
        case let .looseCommits(count): count == 1 ? "1 commit is on no branch" : "\(count) commits are on no branch"
        case .nameInTheWay: "Another branch has a part of this name"
        case .usedElsewhere: "The branch is open in another folder"
        case .newCommits: "The branch has new commits by now"
        case .locked: "Another git command is still running"
        case .noIdentity: "Git does not know who you are"
        case .nothingToCommit: "There is nothing to commit"
        case .unmerged: "The branch has commits that are nowhere else"
        case .foreignFolder: "This folder belongs to another user"
        case .tooSlow: "\(host) did not answer in time"
        case let .host(failure): failure.title(host: host)
        case .other: firstLine ?? "Git ended without saying why"
        }
    }

    /// What to do about it.
    func advice(host: String = "the host") -> String? {
        switch reason {
        case .noConnection, .tooSlow: "Check your connection, then try again."
        case .refusedKey: "Add the key to your account there, or connect the account in the settings."
        case .signedOut: "Connect the account in the settings. Skein then signs in for you."
        case .unknownHost: "Run “ssh -T git@\(host)” once in a terminal and compare the key that it shows."
        case .notThere: "It was moved or deleted, or this account may not see it."
        case .behind: "Sync gets them first and then pushes yours."
        case .protected: "Push your commits to another branch and ask for a merge."
        case .conflicts: "Both sides changed the same lines. Open the files, keep what is right, and mark them as resolved."
        case .changesConflict:
            "Both changed the same lines. Keep what is right in each file. Your changes also stay in “Set aside”."
        case .changesInTheWay: "Commit them, or set them aside and bring them back after."
        case .filesThere: "You set new files with these names aside. Replacing puts the ones in the folder in the Trash."
        case .looseCommits: "Nothing leads to them after you switch. Give them a branch first."
        case .nameInTheWay: "Git cannot have “feature” and “feature/header” at the same time. Choose another name."
        case .usedElsewhere: "Git has a branch in one folder at a time. Go on there, or start a new branch here."
        case .newCommits: "They came after you looked at it. Nothing was deleted."
        case .locked: "Wait for it to end. If none is running, a crashed one left a lock file behind."
        case .noIdentity: "Commits need a name and an email address."
        case .nothingToCommit, .other: nil
        case .unmerged: "Deleting it loses them."
        case .foreignFolder: "Git only works in folders that are yours."
        case let .host(failure): failure.advice
        }
    }

    /// The first line that says what went wrong. Hints and what the other side adds come after it.
    private var firstLine: String? {
        let lines = said.split(separator: "\n").map(String.init)
        let start = lines.first { $0.hasPrefix("fatal: ") || $0.hasPrefix("error: ") } ?? lines.first
        return start.map { line in
            let text = line.replacing(#/^(fatal|error): /#, with: "")
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }
}
