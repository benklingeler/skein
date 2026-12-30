import Foundation

/// A commit in the history of a branch.
nonisolated struct GitCommit: Identifiable, Equatable, Sendable {
    let hash: String
    let parents: [String]
    let author: GitIdentity
    let date: Date
    /// The branches and tags at this commit.
    let labels: [String]
    let subject: String
    let body: String

    var id: String { hash }
    var shortHash: String { String(hash.prefix(7)) }
    var message: String { body.isEmpty ? subject : subject + "\n\n" + body }

    private static let fields = ["%H", "%P", "%an", "%ae", "%ct", "%D", "%s", "%b"]
    static let arguments = ["log", "-z", "--format=" + fields.joined(separator: "%x00")]

    static func list(_ output: String) -> [GitCommit] {
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        return stride(from: 0, to: fields.count - Self.fields.count + 1, by: Self.fields.count).compactMap { start in
            let commit = Array(fields[start ..< start + Self.fields.count])
            guard let seconds = TimeInterval(commit[4]) else { return nil }
            return GitCommit(
                hash: commit[0], parents: commit[1].split(separator: " ").map(String.init),
                author: GitIdentity(name: commit[2], email: commit[3]), date: Date(timeIntervalSince1970: seconds),
                labels: labels(commit[5]), subject: commit[6],
                body: commit[7].trimmed
            )
        }
    }

    /// Reads a list such as "HEAD -> main, tag: v1.0, origin/main".
    private static func labels(_ text: String) -> [String] {
        text.split(separator: ", ").map { label in
            var label = String(label)
            for sign in ["HEAD -> ", "tag: "] where label.hasPrefix(sign) { label.removeFirst(sign.count) }
            return label
        }
        .filter { $0 != "HEAD" && !$0.hasSuffix("/HEAD") }
    }
}

/// Changes that were set aside.
nonisolated struct GitStash: Identifiable, Equatable, Sendable {
    /// Its number changes when another one comes or goes, so this is what names it.
    let commit: String
    let date: Date
    /// The branch it was made on. Nil where a program chose its own words.
    let branch: String?
    let title: String

    var id: String { commit }

    static let arguments = ["stash", "list", "-z", "--format=%H%x00%ct%x00%gs"]
    /// For one without a message.
    private static let untitled = "Changes"
    /// The message where git set the changes aside by itself.
    static let automatic = "autostash"

    static func list(_ output: String) -> [GitStash] {
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        return stride(from: 0, to: fields.count - 2, by: 3).compactMap { start in
            guard let seconds = TimeInterval(fields[start + 1]) else { return nil }
            let text = fields[start + 2]
            // "WIP on main: 1a2b3c4 The last commit" or "On main: The message"
            let match = text.wholeMatch(of: /(WIP on|On) ([^:]+): (.*)/)
            return GitStash(
                commit: fields[start], date: Date(timeIntervalSince1970: seconds), branch: match.map { String($0.2) },
                title: match.map { $0.1 == "On" ? String($0.3) : untitled } ?? (text == automatic ? untitled : text)
            )
        }
    }
}
