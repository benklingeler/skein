import Foundation

/// A place for repositories on a host: the account itself, an organization, or a group with the ones around it.
nonisolated struct HostPlace: Identifiable, Hashable, Sendable {
    /// The number of a group in GitLab. Nil for all others, which the path is enough for.
    var number: Int?
    /// Such as "acme/teams/web".
    let path: String
    /// Such as "Web Team", without the ones around it.
    let name: String
    var isPersonal = false
    var takesRepositories = true
    var takesGroups = false
    /// Who may see a repository there, the most private first.
    var visibilities = HostVisibility.allCases

    var id: String { path }
    /// The path of the group around it. Empty at the top.
    var parent: String { (path as NSString).deletingLastPathComponent }
}

nonisolated enum HostVisibility: String, Codable, CaseIterable, Comparable, Sendable {
    /// The names in the order from few people to all, which are also the words of both hosts.
    case `private`, `internal`, `public`

    var title: String { rawValue.capitalized }

    /// The sentence that explains it.
    func help(on kind: HostKind) -> String {
        switch self {
        case .private: "Only people you add can see it."
        case .internal: kind == .gitlab ? "Everyone with an account on this server can see it." : "Everyone in the company can see it."
        case .public: "Everyone on the internet can see it."
        }
    }

    static func < (left: HostVisibility, right: HostVisibility) -> Bool {
        allCases.firstIndex(of: left)! < allCases.firstIndex(of: right)!
    }
}

/// A repository on a host.
nonisolated struct HostRepository: Identifiable, Hashable, Sendable {
    /// Such as "acme/teams/web/shop".
    let path: String
    let page: URL?
    /// Nil where the host leaves it out, as GitLab does in long lists.
    var visibility: HostVisibility?
    /// Whether it has no commit yet. Long lists do not tell.
    var isEmpty = false
    var isArchived = false
    var changed: Date?
    var summary = ""
    /// The repository that this one is a copy of.
    var parent: String?

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var owner: String { (path as NSString).deletingLastPathComponent }
}

/// The question whether a branch may be merged: a pull request on GitHub, a merge request on GitLab.
nonisolated struct HostRequest: Equatable, Sendable {
    enum State: Sendable {
        case open, draft, merged, closed

        var title: String {
            switch self {
            case .open: "Open"
            case .draft: "Draft"
            case .merged: "Merged"
            case .closed: "Closed"
            }
        }
    }

    let number: Int
    let title: String
    let state: State
    let page: URL
    let target: String
    /// The last commit that is part of it.
    var commit: String?
    /// The number of the project that it is in. A copy has its requests in the original. Only GitLab needs it.
    var project: Int?

    var isOpen: Bool { state == .open || state == .draft }
}

/// What the host did with the last commit of a branch: its tests, builds and deployments.
nonisolated struct HostChecks: Equatable, Sendable {
    enum State: Sendable {
        case running, passed, failed
        /// Someone has to start it, or it was stopped.
        case waiting, stopped

        var title: String {
            switch self {
            case .running: "running"
            case .passed: "passed"
            case .failed: "failed"
            case .waiting: "waiting"
            case .stopped: "stopped"
            }
        }
    }

    let state: State
    let page: URL?
}

/// One part of a long list.
nonisolated struct HostPage<Item: Sendable>: Sendable {
    let items: [Item]
    let next: Int?
}

/// What someone asks for with a new request.
nonisolated struct RequestDraft: Equatable, Sendable {
    var branch: String
    var target: String
    var title: String
    var text = ""
    var isDraft = false
}
