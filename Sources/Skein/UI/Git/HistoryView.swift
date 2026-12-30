import SwiftUI

/// The commits of the branch, the latest first.
struct HistoryView: View {
    let model: GitPanelModel
    let actions: GitPanelActions

    var body: some View {
        if let commits = model.commits {
            if commits.isEmpty {
                PanelNote(title: "No commits yet", text: "The first one shows up here.")
            } else {
                list(commits)
            }
        } else {
            Spacer()
        }
    }

    private func list(_ commits: [GitCommit]) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(commits) { commit in
                        CommitRow(
                            commit: commit, isUnpushed: model.unpushed.contains(commit.hash), model: model, ask: actions.ask
                        )
                    }
                    if model.hasMoreHistory {
                        TextButton(title: "Show More", action: model.readMoreHistory).padding(10)
                    }
                }
                .padding(6)
            }
            .onChange(of: model.commit?.id) { _, commit in
                if let commit { scroller.scrollTo(commit) }
            }
        }
    }
}

private struct CommitRow: View {
    let commit: GitCommit
    let isUnpushed: Bool
    let model: GitPanelModel
    let ask: (Question) -> Void

    var body: some View {
        let isSelected = model.commit?.id == commit.id
        PanelRow(label: "\(commit.subject), \(commit.author.name)", isSelected: isSelected, height: 44) {
            model.detail = isSelected ? nil : .commit(commit)
        } leading: {
            Image(systemName: isUnpushed ? "arrow.up.circle" : "smallcircle.filled.circle")
                .font(.system(size: 11))
                .foregroundStyle(isUnpushed ? Color.brandText : .brandMuted)
                .frame(width: 18)
                .help(isUnpushed ? "Only on this Mac" : "")
                .accessibilityLabel("Only on this Mac")
                .accessibilityHidden(!isUnpushed)
        } content: {
            VStack(alignment: .leading, spacing: 2) {
                Text(commit.subject)
                HStack(spacing: 6) {
                    Text(commit.author.name)
                    Text(commit.date.ageLabel).fixedSize()
                    Text(commit.shortHash).font(.system(size: 10.5, design: .monospaced)).fixedSize()
                    ForEach(commit.labels.prefix(2), id: \.self) { CommitLabel(name: $0) }
                    let more = commit.labels.dropFirst(2)
                    if !more.isEmpty { Text("+\(more.count)").fixedSize().help(more.joined(separator: "\n")) }
                }
                .font(.system(size: 11))
                .foregroundStyle(Color.brandMuted)
            }
        } actions: {
            MenuButton(menu: { NSMenu(menu) }) {
                IconButton(label: "More about this commit", symbol: "ellipsis", action: $0)
            }
        }
        .font(.system(size: 12))
        .contextMenu(menu)
    }

    private var menu: [[MenuAction]] { .commit(commit, model: model, ask: ask) }
}

/// A branch or tag at a commit.
struct CommitLabel: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.system(size: 10.5))
            .foregroundStyle(Color.brandMuted)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .atMost(120)
            .background(Color.brandText.opacity(0.06), in: .rect(cornerRadius: 4))
            .help(name)
    }
}

extension [[MenuAction]] {
    static func commit(_ commit: GitCommit, model: GitPanelModel, ask: @escaping (Question) -> Void) -> [[MenuAction]] {
        let repository = model.repository
        let isLast = commit.hash == repository.status.commit
        let page = model.unpushed.contains(commit.hash) ? nil : repository.pages?.commit(commit.hash)
        let undo = MenuAction("Undo Last Commit", isEnabled: repository.state.canChangeLastCommit) {
            model.detail = nil
            repository.undoCommit(commit.hash)
        }
        return [
            [
                MenuAction("Copy Hash") { NSPasteboard.copy(commit.hash) },
                MenuAction("Copy Message") { NSPasteboard.copy(commit.message) },
            ] + (page.map { page in
                [MenuAction("Open on \(repository.hostName)") { repository.service.openPage(page) }]
            } ?? []),
            [MenuAction("New Branch from Here…") {
                model.page = .branches
                model.naming = .branch(start: commit.hash, title: "New branch from “\(commit.subject)”")
            }],
            (isLast ? [undo] : []) + [MenuAction("Revert…", isEnabled: repository.state.operation == nil) {
                ask(Question(
                    title: "Revert “\(commit.subject)”?",
                    text: "A new commit takes its changes back. The old one stays in the history.",
                    confirm: "Revert", isDestructive: false
                ) { repository.revert(commit) })
            }],
        ]
    }
}
