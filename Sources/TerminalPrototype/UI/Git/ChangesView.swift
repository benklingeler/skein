import SwiftUI

/// The files that differ from the last commit, and the form that commits them.
struct ChangesView: View {
    let model: GitPanelModel
    let actions: GitPanelActions

    private var repository: GitRepository { model.repository }

    var body: some View {
        if let operation = repository.state.operation {
            OperationBlock(operation: operation, repository: repository, ask: actions.ask)
            PanelLine()
        }
        if repository.status.changes.isEmpty, model.stashes.isEmpty {
            if repository.state.operation == nil { nothing } else { Spacer() }
        } else {
            list
            if !model.choices.isEmpty, repository.state.operation == nil {
                PanelLine()
                CommitForm(model: model, ask: actions.ask)
            }
        }
    }

    /// Offers the next step instead of an empty list.
    @ViewBuilder private var nothing: some View {
        let label = SyncLabel(repository)
        if repository.status.commit == nil {
            PanelNote(title: "Nothing here yet", text: "New files in this folder show up here, ready for the first commit.")
        } else {
            PanelNote(title: "No changes", text: label.map { $0.isQuiet ? "Everything is committed." : $0.help } ?? "") {
                if let label, !label.isQuiet {
                    TextButton(title: label.title, symbol: label.symbol, isMain: true, action: actions.sync)
                }
                if repository.canAskForMerge, let kind = repository.pages?.kind {
                    TextButton(title: "New \(kind.requestName)…") { model.page = .request }
                }
            }
        }
    }

    private var list: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    let conflicts = repository.status.conflicts
                    if !conflicts.isEmpty {
                        PanelTitle(GitRepository.count(conflicts.count, "conflict"))
                        ForEach(conflicts, id: \.row) { ConflictRow(change: $0, model: model, actions: actions) }
                    }
                    if !model.choices.isEmpty {
                        title
                        ForEach(model.choices, id: \.row) { ChangeRow(change: $0, model: model, actions: actions) }
                    }
                    if !model.stashes.isEmpty {
                        PanelTitle("Set aside")
                        ForEach(model.stashes) { StashRow(stash: $0, repository: repository) }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.file?.row) { _, row in
                if let row { scroller.scrollTo(row) }
            }
        }
    }

    private var title: some View {
        HStack(spacing: 6) {
            CheckButton(
                label: model.markOfAll == .on ? "Leave all out of the next commit" : "Put all into the next commit",
                mark: model.markOfAll, action: model.toggleAll
            )
            PanelTitle(text: GitRepository.count(model.choices.count, "changed file"), inset: 0) {
                MenuButton(menu: menu) { IconButton(label: "Set aside or discard", symbol: "ellipsis", action: $0) }
            }
        }
        .padding(.leading, 8)
        .disabled(repository.state.operation != nil)
    }

    private func menu() -> NSMenu {
        let changes = model.choices.filter { !$0.isSubmodule }
        return NSMenu([
            [MenuAction("Set Aside", isEnabled: repository.status.commit != nil) { repository.setAside() }],
            [MenuAction("Discard All Changes…", isEnabled: !changes.isEmpty) {
                actions.ask(.discard(changes, in: repository))
            }],
        ])
    }
}

private extension GitChange {
    /// The list keeps a row as long as its ID stays, and a resolved file needs another one.
    var row: String { isConflict ? "conflict \(path)" : path }
}

private struct ChangeRow: View {
    let change: GitChange
    let model: GitPanelModel
    let actions: GitPanelActions

    var body: some View {
        let mark = model.mark(of: change)
        PanelRow(label: change.summary, isSelected: model.file?.id == change.id) {
            model.detail = model.file?.id == change.id ? nil : .file(change.id)
        } leading: {
            CheckButton(
                label: mark == .on ? "Leave \(change.name) out of the next commit" : "Put \(change.name) into the next commit",
                mark: mark
            ) { model.toggle(change) }
                .disabled(model.repository.state.operation != nil)
        } content: {
            FileName(change: change)
            Spacer(minLength: 6)
            if let word = change.word { Text(word).font(.system(size: 11)).foregroundStyle(Color.brandMuted).fixedSize() }
        } actions: {
            if !change.isSubmodule {
                IconButton(label: "Discard Changes…", symbol: "arrow.uturn.backward", action: discard)
            }
            if change.canOpen { IconButton(label: "Open", symbol: "arrow.up.forward.square") { actions.open(change) } }
        }
        .font(.system(size: 12))
        .help(change.summary)
        .contextMenu(menu)
    }

    private func discard() { actions.ask(.discard([change], in: model.repository)) }

    private var menu: [[MenuAction]] {
        let file = URL(filePath: model.repository.folder.root).appending(path: change.path)
        let isThere = change.kind != .deleted
        return [
            [MenuAction("Open", isEnabled: change.canOpen) { actions.open(change) }],
            [
                MenuAction("Show in Finder", isEnabled: isThere) { NSWorkspace.shared.activateFileViewerSelecting([file]) },
                MenuAction("Copy Path") { NSPasteboard.copy(change.path) },
            ],
            [MenuAction("Discard Changes…", isEnabled: !change.isSubmodule, act: discard)]
                + (change.isNew && !change.isSubmodule
                    ? [MenuAction("Ignore This \(change.isFolder ? "Folder" : "File")") { model.repository.ignore([change]) }] : []),
        ]
    }
}

private struct StashRow: View {
    let stash: GitStash
    let repository: GitRepository
    /// The row stays until git is done, and a second press would find nothing.
    @State private var isTaken = false

    var body: some View {
        PanelRow(label: "Bring back \(stash.title)", action: bringBack) {
            Image(systemName: "tray").font(.system(size: 12)).foregroundStyle(Color.brandMuted).frame(width: 22)
                .accessibilityHidden(true)
        } content: {
            Text(stash.title).layoutPriority(1)
            if let branch = stash.branch { Text(branch).foregroundStyle(Color.brandMuted).truncationMode(.middle) }
            Spacer(minLength: 6)
            Text(stash.date.ageLabel).font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.brandMuted).fixedSize()
        } actions: {
            TextButton(title: "Bring Back", size: .small, action: bringBack)
            IconButton(label: "Delete", symbol: "trash", action: delete)
        }
        .font(.system(size: 12))
        .contextMenu([[MenuAction("Bring Back", act: bringBack)], [MenuAction("Delete", act: delete)]])
    }

    private func bringBack() { take { repository.bringBack($0) } }
    private func delete() { take(repository.drop) }

    private func take(_ step: (GitStash) -> Task<Bool, Never>) {
        guard !isTaken else { return }
        isTaken = true
        let work = step(stash)
        Task { isTaken = await work.value }
    }
}

extension Question {
    static func discard(_ changes: [GitChange], in repository: GitRepository) -> Question {
        let isNew = changes.allSatisfy(\.isNew)
        let isGone = changes.allSatisfy { $0.kind == .deleted }
        let what = changes.count == 1 ? changes[0].name : "\(changes.count) files"
        let it = changes.count == 1 ? "It" : "They"
        return Question(
            title: isNew ? "Delete \(what)?" : "Discard the changes in \(what)?",
            text: isNew ? "\(it) will be in the Trash."
                : isGone ? "\(it) will be back as in the last commit."
                : "\(it) will be as in the last commit. What is in \(it == "It" ? "it" : "them") now will be in the Trash.",
            confirm: isNew ? "Move to Trash" : "Discard"
        ) { repository.discard(changes) }
    }
}
