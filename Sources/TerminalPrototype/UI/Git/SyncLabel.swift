import Foundation

/// What the button for the next step says.
struct SyncLabel: Equatable {
    let title: String
    /// What is left of it in a narrow window.
    var short = ""
    let symbol: String
    let help: String
    /// Whether nothing has to be done.
    var isQuiet = false

    /// Nil while there is no next step.
    init?(_ repository: GitRepository, now: Date = .now) {
        let (host, branch) = (repository.hostName, repository.state.headName)
        let count = GitRepository.count
        switch repository.state.step {
        case .create:
            title = "Publish Repository…"
            symbol = "icloud.and.arrow.up"
            help = "The repository is only on this Mac. This puts it on GitHub or GitLab."
        case .publish:
            title = "Publish Branch"
            symbol = "icloud.and.arrow.up"
            help = "\(branch) is only on this Mac. This puts it on \(host)."
        case .finish:
            title = "Finish Branch…"
            symbol = "flag.checkered"
            help = "\(branch) is gone on \(host), mostly because it was merged. This deletes it here too."
        case let .pull(behind):
            (title, short) = ("Pull \(behind)", "\(behind)")
            symbol = "arrow.down"
            help = "\(count(behind, "new commit")) on \(host)"
        case let .push(ahead):
            (title, short) = ("Push \(ahead)", "\(ahead)")
            symbol = "arrow.up"
            help = "\(count(ahead, "commit")) \(ahead == 1 ? "is" : "are") only on this Mac"
        case let .sync(behind, ahead):
            (title, short) = ("Sync ↓\(behind) ↑\(ahead)", "↓\(behind) ↑\(ahead)")
            symbol = "arrow.up.arrow.down"
            help = "\(count(behind, "new commit")) on \(host), \(ahead) only on this Mac. "
                + "This gets theirs, then pushes yours."
        case .fetch:
            isQuiet = true
            if let failure = repository.fetchFailure {
                title = "Not checked"
                symbol = "arrow.clockwise"
                help = "\(failure.title(host: host)). Click to try again."
            } else {
                title = "Up to date"
                symbol = "checkmark"
                help = Self.lastLook(repository.lastFetch, host: host, now: now)
            }
        case .none:
            return nil
        }
    }

    private static func lastLook(_ date: Date?, host: String, now: Date) -> String {
        guard let date else { return "Click to look for new commits on \(host)" }
        let time = now.timeIntervalSince(date) < 60 ? "a moment ago" : date.formatted(
            .relative(presentation: .numeric).locale(Locale(identifier: "en_US"))
        )
        return "Looked for new commits on \(host) \(time). Click to look again."
    }
}
