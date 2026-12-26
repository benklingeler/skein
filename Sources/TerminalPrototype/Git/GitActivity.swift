import Foundation

/// What git is doing in a repository because someone asked for it.
nonisolated enum GitActivity: Equatable, Sendable {
    case fetching, pulling, pushing, publishing, syncing, asking
    case choosing, committing, undoing, discarding, settingAside, bringingBack, resolving, continuing, aborting
    case switching, creatingBranch, deletingBranch, merging, finishing, reverting

    /// Shown while it runs.
    var title: String {
        switch self {
        case .fetching: "Fetching"
        case .pulling: "Pulling"
        case .pushing: "Pushing"
        case .publishing: "Publishing"
        case .syncing: "Syncing"
        case .asking: "Creating the request"
        case .choosing: "Changing"
        case .committing: "Committing"
        case .undoing: "Undoing"
        case .discarding: "Discarding"
        case .settingAside: "Setting aside"
        case .bringingBack: "Bringing back"
        case .resolving: "Resolving"
        case .continuing: "Continuing"
        case .aborting: "Taking back"
        case .switching: "Switching"
        case .creatingBranch: "Creating"
        case .deletingBranch: "Deleting"
        case .merging: "Merging"
        case .finishing: "Finishing"
        case .reverting: "Reverting"
        }
    }

    /// Shown when it did not work, before the reason.
    var failed: String {
        switch self {
        case .fetching: "Not fetched"
        case .pulling: "Not pulled"
        case .pushing: "Not pushed"
        case .publishing: "Not published"
        case .syncing: "Not synced"
        case .asking: "Not created"
        case .choosing: "Not changed"
        case .committing: "Not committed"
        case .undoing: "Not undone"
        case .discarding: "Not discarded"
        case .settingAside: "Not set aside"
        case .bringingBack: "Not brought back"
        case .resolving: "Not resolved"
        case .continuing: "Not continued"
        case .aborting: "Not taken back"
        case .switching: "Not switched"
        case .creatingBranch: "Not created"
        case .deletingBranch: "Not deleted"
        case .merging: "Not merged"
        case .finishing: "Not finished"
        case .reverting: "Not reverted"
        }
    }

    /// Whether the host takes part.
    var usesHost: Bool {
        switch self {
        case .fetching, .pulling, .pushing, .publishing, .syncing, .asking, .finishing: true
        default: false
        }
    }

    /// Whether it can take a while and be stopped without harm. Hooks can run tests before a commit.
    var canStop: Bool { usesHost || self == .committing }
}

/// Something that did not work, with what the user can do about it.
struct GitTrouble: Identifiable {
    struct Remedy: Identifiable {
        let title: String
        let help: String
        let act: () -> Void

        var id: String { title }
    }

    let id = UUID()
    let activity: GitActivity
    let failure: GitFailure
    /// What people call the host.
    let host: String
    var remedies: [Remedy] = []

    /// What did not work, in a word or two. Changes that came back with conflicts are what happened after it did.
    var short: String { failure.reason == .changesConflict ? "Has conflicts" : activity.failed }
    var title: String { failure.title(host: host) }
    var headline: String { failure.reason == .changesConflict ? title : "\(activity.failed): \(title)" }
    var advice: String? { failure.advice(host: host) }
}

/// Something that worked, said once.
struct GitNotice: Identifiable {
    /// What can be done with it, mostly taking it back.
    struct Action {
        var title = "Undo"
        let act: () -> Void
    }

    let id = UUID()
    let text: String
    var action: Action?

    init(text: String, undo: (() -> Void)? = nil) {
        self.text = text
        action = undo.map { Action(act: $0) }
    }

    init(text: String, action: Action?) {
        self.text = text
        self.action = action
    }
}
