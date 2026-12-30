import AppKit

/// What can be done with a repository as a whole, wherever it is shown.
extension GitRepository {
    /// Such as "group/project, on GitLab". Before git told the state, nobody knows more than the name.
    var place: String {
        guard isRead else { return name }
        if let pages { return "\(pages.path), on \(pages.name)" }
        return "\(name), " + (state.remote.map { "goes to \($0.address.text)" } ?? "only on this Mac")
    }

    func menu(publish: @escaping () -> Void) -> [[MenuAction]] {
        [hostActions(publish: publish), [
            MenuAction("Fetch", isEnabled: state.remote != nil && !isBusy) { [self] in fetch() },
            MenuAction("Show in Finder") { [folder] in
                NSWorkspace.shared.open(URL(filePath: folder.root, directoryHint: .isDirectory))
            },
        ]]
    }

    private func hostActions(publish: @escaping () -> Void) -> [MenuAction] {
        guard let remote = state.remote else { return isRead ? [MenuAction("Publish Repository…", act: publish)] : [] }
        let copy = MenuAction("Copy Clone Address") { NSPasteboard.copy(remote.address.text) }
        guard let pages else { return [copy] }
        var actions = [MenuAction("Open on \(hostName)") { [service] in service.openPage(pages.start) }]
        if !state.isOnDefaultBranch, !status.isUpstreamGone, let page = state.remoteBranch.flatMap(pages.branch) {
            actions.append(MenuAction("Open Branch on \(hostName)") { [service] in service.openPage(page) })
        }
        return actions + [MenuAction("Copy Web Address") { NSPasteboard.copy(pages.start.absoluteString) }, copy]
    }

    /// Does what the button for the next step says.
    func takeStep(publish: () -> Void, ask: (Question) -> Void) {
        guard isRead, !isBusy else { return }
        switch state.step {
        case .create: publish()
        // Nothing can get lost if the host merged everything.
        case .finish where !isFinished: ask(.finish(self))
        case .finish: finishBranch()
        default: sync()
        }
    }
}

extension Question {
    static func finish(_ repository: GitRepository) -> Question {
        Question(
            title: "Delete “\(repository.state.headName)” on this Mac?",
            text: "It is gone on \(repository.hostName), mostly because it was merged. Skein goes to "
                + "\(repository.state.defaultBranch ?? "the default branch"), gets the latest commits and deletes the branch here.",
            confirm: "Finish Branch"
        ) { repository.finishBranch() }
    }
}
