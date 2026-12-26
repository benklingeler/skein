import Foundation

/// The settings of git that count in a repository: its own, over the ones of the user and of the Mac.
nonisolated struct GitConfig: Equatable, Sendable {
    static let arguments = ["config", "--null", "--list"]

    /// Every value of a name, the one that counts last.
    private var values: [String: [String]] = [:]
    private var names: [String] = []

    init() {}

    init(_ output: String) {
        for entry in output.split(separator: "\0") {
            let parts = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            add(parts.count > 1 ? String(parts[1]) : nil, to: String(parts[0]))
        }
    }

    /// Reads a file such as .git/config, without the ones that it includes.
    init(file text: String) {
        var section = ""
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if let match = line.wholeMatch(of: /\[([A-Za-z0-9.-]+)(?:\s+"(.*)")?\].*/) {
                section = match.1.lowercased() + "." + (match.2.map { $0.replacing(/\\(.)/) { $0.1 } + "." } ?? "")
            } else if let match = line.wholeMatch(of: /([A-Za-z][A-Za-z0-9-]*)\s*(?:=\s*(.*))?/) {
                add(match.2.map(Self.value), to: section + match.1.lowercased())
            }
        }
    }

    /// Without quotes, and without a comment after it.
    private static func value(_ text: Substring) -> String {
        var (value, isQuoted, isEscaped) = ("", false, false)
        for character in text {
            if isEscaped {
                value.append(["n": "\n", "t": "\t"][character] ?? character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "\"" {
                isQuoted.toggle()
            } else if !isQuoted, "#;".contains(character) {
                break
            } else {
                value.append(character)
            }
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    /// A name without a value means yes.
    private mutating func add(_ value: String?, to name: String) {
        if values[name] == nil { names.append(name) }
        values[name, default: []].append(value ?? "true")
    }

    subscript(name: String) -> String? { values[name]?.last }

    /// In the order of the file, which is the one in which they were added.
    var remotes: [GitRemote] {
        names.compactMap { name in
            guard name.hasPrefix("remote."), name.hasSuffix(".url") else { return nil }
            let remote = String(name.dropFirst("remote.".count).dropLast(".url".count))
            // Git fetches from the first address and pushes to all of them.
            return values[name]?.first.flatMap(RemoteAddress.init).map { GitRemote(name: remote, address: $0) }
        }
    }

    /// Who the next commit is from.
    var identity: GitIdentity { GitIdentity(name: self["user.name"] ?? "", email: self["user.email"] ?? "") }

    /// The setting for the account that signs in to a server, where someone has several.
    static func username(at server: String) -> String { "credential.https://\(server).username" }

    /// Whether what a branch follows is its own other side. One that began at "origin/main" follows that branch, but its
    /// commits belong there only if the user told git so.
    func followsItself(_ branch: String) -> Bool {
        guard let remote = self["branch.\(branch).remote"], remote != "." else { return false }
        return ["upstream", "tracking"].contains(self["push.default"] ?? "")
            || self["branch.\(branch).merge"] == "refs/heads/\(branch)"
    }

    /// Whether a push also makes the branch follow its own other side. Someone who told git to push each branch to its
    /// own name has a reason to follow another one.
    func canFollowItself(_ branch: String) -> Bool {
        !followsItself(branch) && (self["push.default"] != "current" || self["branch.\(branch).merge"] == nil)
    }

    /// What git keeps about a branch, such as the one that it follows.
    func settings(of branch: String) -> [(name: String, value: String)] {
        let start = "branch.\(branch)."
        // "branch.fix.2.remote" belongs to the branch "fix.2".
        return names.filter { $0.hasPrefix(start) && !$0.dropFirst(start.count).contains(".") }
            .flatMap { name in (values[name] ?? []).map { (name, $0) } }
    }

    /// The other side of a branch, or the usual one. A branch without its own goes where git would push it.
    func remote(of branch: String?) -> GitRemote? {
        let follows = branch.flatMap { self["branch.\($0).remote"] }
        let pushes = branch.flatMap { self["branch.\($0).pushremote"] } ?? self["remote.pushdefault"]
        let names = branch.map(followsItself) == true ? [follows, "origin"] : [pushes, follows, "origin"]
        let remotes = remotes
        return names.lazy.compactMap { name in remotes.first { $0.name == name } }.first ?? remotes.first
    }

    enum PullStyle: Equatable, Sendable {
        case merge, rebase(keepsMerges: Bool)
    }

    /// What a pull does on a branch when both sides have new commits. Nil if the user did not say it.
    func pullStyle(of branch: String?) -> PullStyle? {
        let value = branch.flatMap { self["branch.\($0).rebase"] } ?? self["pull.rebase"]
        return value.map { value in
            switch value.lowercased() {
            case "false", "no", "off", "0": .merge
            case "merges", "m": .rebase(keepsMerges: true)
            default: .rebase(keepsMerges: false)
            }
        }
    }
}

nonisolated struct GitRemote: Hashable, Sendable {
    let name: String
    let address: RemoteAddress
}

/// The name and the email address in a commit.
nonisolated struct GitIdentity: Codable, Hashable, Sendable {
    var name: String
    var email: String

    var isComplete: Bool { !name.isEmpty && !email.isEmpty }
}
