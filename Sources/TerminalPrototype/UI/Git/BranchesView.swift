import SwiftUI

/// The branches here and on the host. One field searches them and names a new one.
struct BranchesView: View {
    let model: GitPanelModel
    let actions: GitPanelActions
    @State private var text = ""
    @State private var selected = 0

    private enum Entry: Identifiable {
        case branch(GitBranch)
        case create(name: String, start: String?)

        var id: String {
            switch self {
            case let .branch(branch): branch.id
            case let .create(name, start): "new \(name) \(start ?? "")"
            }
        }
    }

    private var repository: GitRepository { model.repository }
    private var branches: [GitBranch] { model.branches ?? [] }

    var body: some View {
        if let naming = model.naming {
            BranchNameForm(naming: naming, model: model).id("\(naming)")
        } else {
            HStack(spacing: 8) {
                SearchMark()
                CommandField(prompt: "Search, or name a new branch", text: $text, onCommand: command)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
        }
        PanelLine()
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if text.isEmpty { sections } else { found }
                }
                // Another list, or it would keep the rows that both have.
                .id(text.isEmpty)
                .padding(6)
            }
            .onChange(of: selected) { _, index in
                if entries.indices.contains(index) { scroller.scrollTo(entries[index].id) }
            }
        }
        .onChange(of: text) { selected = 0 }
    }

    // MARK: - Lists

    @ViewBuilder private var sections: some View {
        let gone = branches.filter { $0.isUpstreamGone && !$0.isCurrent && $0.worktree == nil }
        PanelTitle(text: "On this Mac") {
            if !gone.isEmpty {
                TextButton(title: "Clean Up…", help: "Deletes what is gone on \(repository.hostName)", size: .small) {
                    actions.ask(.cleanUp(gone, in: repository))
                }
            }
        }
        ForEach(branches.filter { !$0.isRemote }) { row($0, isSelected: false) }
        let others = branches.filter(\.isRemote)
        if !others.isEmpty {
            PanelTitle("Only on \(repository.hostName)")
            ForEach(others) { row($0, isSelected: false) }
        }
    }

    /// What fits the text, then what the text could name.
    private var entries: [Entry] {
        guard !text.isEmpty else { return [] }
        let found = SearchRank.sort(branches, by: text, name: \.localName, note: \.subject).map(Entry.branch)
        let name = GitBranch.name(from: text)
        guard !name.isEmpty, !branches.contains(where: { $0.localName == name }) else { return found }
        var new = [Entry.create(name: name, start: nil)]
        if !repository.state.isOnDefaultBranch, let main = repository.state.defaultBranch, repository.status.commit != nil {
            new.append(.create(name: name, start: main))
        }
        return found + new
    }

    @ViewBuilder private var found: some View {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            switch entry {
            case let .branch(branch): row(branch, isSelected: index == selected)
            case let .create(name, start):
                PanelRow(label: "Create the branch \(name)", isSelected: index == selected) { choose(entry) } leading: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .medium)).frame(width: 18).accessibilityHidden(true)
                } content: {
                    Text("Create “\(name)”").truncationMode(.middle)
                    if let start { Text("from \(start)").foregroundStyle(Color.brandMuted).fixedSize() }
                } actions: {}
                    .font(.system(size: 12))
            }
        }
    }

    private func command(_ command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown): selected = min(selected + 1, max(0, entries.count - 1))
        case #selector(NSResponder.moveUp): selected = max(selected - 1, 0)
        case #selector(NSResponder.insertNewline):
            if entries.indices.contains(selected) { choose(entries[selected]) }
        default: return false
        }
        return true
    }

    private func choose(_ entry: Entry) {
        switch entry {
        case let .branch(branch): choose(branch)
        case let .create(name, start): repository.createBranch(name, from: start)
        }
        text = ""
    }

    private func choose(_ branch: GitBranch) {
        if let folder = branch.worktree {
            actions.openFolder(folder)
        } else if !branch.isCurrent {
            repository.switchTo(branch)
        }
    }

    // MARK: - Row

    /// What a click on the row does.
    private func label(of branch: GitBranch) -> String {
        if branch.isCurrent { return "\(branch.localName), the current branch" }
        return branch.worktree == nil ? "Switch to \(branch.localName)" : "Open the folder of \(branch.localName)"
    }

    private func row(_ branch: GitBranch, isSelected: Bool) -> some View {
        PanelRow(label: label(of: branch), isSelected: isSelected) { choose(branch) } leading: {
            Image(systemName: branch.isCurrent ? "checkmark" : branch.isRemote ? "cloud" : "arrow.triangle.branch")
                .font(.system(size: 11, weight: branch.isCurrent ? .semibold : .regular))
                .foregroundStyle(branch.isCurrent ? Color.brandText : .brandMuted)
                .frame(width: 18)
                .accessibilityHidden(true)
        } content: {
            Text(branch.localName).fontWeight(branch.isCurrent ? .medium : .regular).truncationMode(.middle)
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                if let folder = branch.worktree { Text("in \(folder.folderName)").truncationMode(.middle).atMost(110) }
                if branch.isUpstreamGone { Text("gone on \(repository.hostName)") }
                if branch.behind > 0 { Text("↓\(branch.behind)") }
                if branch.ahead > 0 { Text("↑\(branch.ahead)") }
                Text(branch.date.ageLabel).frame(minWidth: 34, alignment: .trailing)
            }
            .fixedSize()
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color.brandMuted)
        } actions: {
            MenuButton(menu: { NSMenu(menu(for: branch)) }) {
                IconButton(label: "More about \(branch.localName)", symbol: "ellipsis", action: $0)
            }
        }
        .font(.system(size: 12))
        .help(branch.worktree.map { "Open in \($0.abbreviatingHome)" } ?? branch.subject)
        .contextMenu(menu(for: branch))
    }

    private func menu(for branch: GitBranch) -> [[MenuAction]] {
        let name = branch.localName
        let current = repository.state.headName
        return [
            [
                MenuAction(branch.worktree == nil ? "Switch to It" : "Open Its Folder", isEnabled: !branch.isCurrent) {
                    choose(branch)
                },
                MenuAction("Merge into “\(current)”", isEnabled: !branch.isCurrent && repository.state.operation == nil) {
                    repository.merge(branch)
                },
            ],
            [
                MenuAction("New Branch from Here…") {
                    model.naming = .branch(start: branch.name, title: "New branch from “\(name)”")
                },
                MenuAction("Rename…", isEnabled: !branch.isRemote) { model.naming = .rename(branch) },
            ],
            [MenuAction("Copy Name") { NSPasteboard.copy(name) }]
                + (page(of: branch).map { page in
                    [MenuAction("Open on \(repository.hostName)") { repository.service.openPage(page) }]
                } ?? []),
            branch.isRemote ? [] : [MenuAction(
                "Delete", isEnabled: !branch.isCurrent && branch.worktree == nil && name != repository.state.defaultBranch
            ) { repository.delete([branch]) }],
        ]
    }

    private func page(of branch: GitBranch) -> URL? {
        guard branch.isRemote || branch.upstream != nil && !branch.isUpstreamGone else { return nil }
        return repository.pages?.branch(branch.isRemote ? branch.localName : String(
            (branch.upstream ?? "").drop { $0 != "/" }.dropFirst()
        ))
    }
}

/// Asks for the name of a new branch, or for another one.
private struct BranchNameForm: View {
    let naming: GitPanelModel.Naming
    let model: GitPanelModel
    @State private var text = ""

    var body: some View {
        let name = GitBranch.name(from: text)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            CommandField(prompt: "feature/new-header", text: $text, size: 12) { command in
                switch command {
                case #selector(NSResponder.insertNewline): save(name)
                case #selector(NSResponder.cancelOperation): model.naming = nil
                default: return false
                }
                return true
            }
            .panelField()
            HStack(spacing: 6) {
                Text(hint(name))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                TextButton(title: "Cancel") { model.naming = nil }
                TextButton(title: button, isMain: true) { save(name) }.disabled(!isNew(name))
            }
        }
        .padding(12)
        .onAppear { if case let .rename(branch) = naming { text = branch.name } }
    }

    private var title: String {
        switch naming {
        case let .rename(branch): "New name for “\(branch.name)”"
        case let .branch(_, title): title
        case .commits:
            "New branch for \(GitRepository.count(model.repository.status.ahead, "commit")) "
                + "from “\(model.repository.state.headName)”"
        }
    }

    private var button: String {
        switch naming {
        case .rename: "Rename"
        case .branch: "Create"
        case .commits: "Move and Publish"
        }
    }

    private func isNew(_ name: String) -> Bool {
        !name.isEmpty && !(model.branches ?? []).contains { !$0.isRemote && $0.name == name }
    }

    private func hint(_ name: String) -> String {
        if case let .rename(branch) = naming, name == branch.name { return "" }
        if !name.isEmpty, !isNew(name) { return "There is a branch with this name" }
        return name == text ? "" : "Becomes \(name)"
    }

    private func save(_ name: String) {
        guard isNew(name) else { return }
        switch naming {
        case let .rename(branch): model.repository.rename(branch, to: name)
        case let .branch(start, _): model.repository.createBranch(name, from: start)
        case .commits: model.repository.moveCommits(to: name)
        }
        model.naming = nil
    }
}

extension Question {
    static func cleanUp(_ branches: [GitBranch], in repository: GitRepository) -> Question {
        let names = branches.prefix(8).map(\.name) + (branches.count > 8 ? ["and \(branches.count - 8) more"] : [])
        return Question(
            title: "Delete \(branches.count == 1 ? "this branch" : "these \(branches.count) branches") on this Mac?",
            text: names.joined(separator: "\n") + "\n\nThey are gone on \(repository.hostName), mostly because they were merged.",
            confirm: "Delete"
        ) { repository.delete(branches, evenUnmerged: true) }
    }
}
