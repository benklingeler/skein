import SwiftUI

/// Git stopped in the middle of a merge or something like it. Says what is left to do, and how to get out.
struct OperationBlock: View {
    let operation: GitOperation
    let repository: GitRepository
    let ask: (Question) -> Void

    private var conflicts: Int { repository.status.conflicts.count }

    private var text: String {
        let next = conflicts == 0 ? "All conflicts are resolved. Go on when the files are right."
            : "Both sides changed the same lines. Resolve \(GitRepository.count(conflicts, "file")), then go on."
        return repository.state.hasChangesAside ? next + " Your other changes come back at the end." : next
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Alarm()
                VStack(alignment: .leading, spacing: 3) {
                    Text(operation.title).font(.system(size: 12, weight: .medium))
                    Text(text)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.brandMuted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                TextButton(title: "Continue", isMain: true) { repository.continueOperation() }
                    .disabled(conflicts > 0 || repository.isBusy)
                if operation != .merge {
                    TextButton(title: "Skip Commit…", help: "Goes on without the commit that has the conflicts") {
                        ask(Question(
                            title: "Skip this commit?", text: "Its changes will be missing on the branch.", confirm: "Skip"
                        ) { repository.skipCommit() })
                    }
                }
                TextButton(title: "Take Back…", help: "Goes back to how it was before") {
                    ask(Question(
                        title: "Take everything back?",
                        text: "The branch will be as it was before. Conflicts that you resolved are lost.", confirm: "Take Back"
                    ) { repository.abortOperation() })
                }
            }
            .padding(.leading, 20)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A file that both sides changed in the same place.
struct ConflictRow: View {
    let change: GitChange
    let model: GitPanelModel
    let actions: GitPanelActions
    @State private var hasMarks = true
    @State private var isWrittenByHand = false

    var body: some View {
        PanelRow(label: change.summary, isSelected: model.file?.id == change.id, keepsActions: true) {
            model.detail = model.file?.id == change.id ? nil : .file(change.id)
        } leading: {
            Alarm().frame(width: 22)
        } content: {
            FileName(change: change)
            if change.isDeletedOnOneSide, let word = change.word {
                Text(word).font(.system(size: 11)).foregroundStyle(Color.brandMuted)
            }
        } actions: {
            IconButton(label: "Open", symbol: "arrow.up.forward.square") { actions.open(change) }
            if isWrittenByHand {
                TextButton(title: "Mark as Resolved", size: .small) { resolve(.both) }
            } else {
                MenuButton(menu: { NSMenu(menu) }) { TextButton(title: "Resolve", size: .small, action: $0) }
            }
        }
        .font(.system(size: 12))
        .contextMenu(menu)
        .task(id: model.repository.looks) {
            hasMarks = model.repository.hasMarks(change)
            isWrittenByHand = model.repository.isWrittenByHand(change)
        }
    }

    private func resolve(_ side: GitRepository.Side) { model.repository.resolve([change], with: side) }

    /// Puts the version of one side in the place of the file, which can be the work of someone by now.
    private func take(_ side: GitRepository.Side, _ title: String) -> MenuAction {
        MenuAction(isWrittenByHand ? title + "…" : title) {
            guard isWrittenByHand else { return resolve(side) }
            actions.ask(Question(
                title: "Replace \(change.name)?",
                text: "Nothing in it is marked as a conflict any more. What was written to resolve it is lost.",
                confirm: title
            ) { resolve(side) })
        }
    }

    private var menu: [[MenuAction]] {
        [
            [MenuAction("Open to Resolve by Hand") { actions.open(change) }],
            [take(.mine, "Keep Mine"), take(.theirs, "Take Theirs")],
            [MenuAction("Mark as Resolved", isEnabled: !hasMarks) { resolve(.both) }],
        ]
    }
}
