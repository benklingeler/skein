import SwiftUI

/// All repositories on this Mac, with what each of them needs.
struct RepositoriesView: View {
    struct Actions {
        /// Goes to the workspace of a repository.
        let open: (GitRepository) -> Void
        let openTab: (GitRepository) -> Void
        let publish: (GitRepository) -> Void
        let create: () -> Void
        let clone: () -> Void
        let chooseFolder: () -> Void
        let installGit: () -> Void
        let ask: (Question) -> Void
    }

    let model: RepositoriesModel
    let actions: Actions

    var body: some View {
        VStack(spacing: PaneAreaView.gap) {
            header
            VStack(spacing: 0) {
                filters
                Rectangle().fill(Color.brandLine).frame(height: 1)
                list.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: Palette.paneBackground(model.service.settings)))
            .clipShape(.rect(cornerRadius: 10))
        }
        .padding([.horizontal, .bottom], PaneAreaView.gap)
        .foregroundStyle(Color.brandText)
        .background(Color.brandFrame)
        .onChange(of: model.text) { model.selection = model.text.isEmpty ? nil : model.found.first?.id }
    }

    // MARK: - Header

    private var header: some View {
        @Bindable var model = model
        let isAsking = model.list.waiting > 0
        return HStack(spacing: 6) {
            HStack(spacing: 6) {
                SearchMark()
                CommandField(prompt: "Search repositories", text: $model.text, onCommand: takes)
            }
            .panelField()
            .frame(maxWidth: 280)
            Spacer(minLength: 8)
            if isAsking {
                ProgressView().controlSize(.small)
                Text("\(model.list.waiting) left").font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.brandMuted)
                    .padding(.trailing, 6)
            }
            Group {
                TextButton(title: "Fetch All", help: "Looks for new commits on every host") {
                    Task { await model.list.fetchAll() }
                }
                TextButton(
                    title: "Pull All", help: "Gets the new commits of every repository that has no changes or commits of its own"
                ) {
                    Task { await model.list.pullAll() }
                }
            }
            .disabled(isAsking || model.list.repositories.isEmpty)
            TextButton(title: "Clone…", help: "Gets a repository from GitHub, GitLab or any address", action: actions.clone)
            TextButton(title: "New…", help: "Creates a repository here and on GitHub or GitLab", isMain: true, action: actions.create)
        }
        .lineLimit(1)
        .frame(height: 36)
    }

    private var filters: some View {
        HStack(spacing: 2) {
            ForEach(model.filters, id: \.filter) { entry in
                PanelTab(title: entry.filter.title, count: entry.count, isSelected: model.filter == entry.filter) {
                    model.filter = entry.filter
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: GitPanelView.headerHeight)
    }

    // MARK: - List

    @ViewBuilder private var list: some View {
        if model.service.program == nil {
            PanelNote(title: "Git is not on this Mac yet", text: "It is part of the developer tools of macOS.") {
                TextButton(title: "Install Git…", isMain: true, action: actions.installGit)
            }
        } else if !model.list.isKnown {
            ProgressView().controlSize(.small).accessibilityLabel("Looking for repositories")
        } else if model.list.repositories.isEmpty {
            noRepositories
        } else if model.rows.isEmpty {
            PanelNote(title: model.text.isEmpty ? model.filter.empty : "Nothing found")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if model.text.isEmpty {
                            ForEach(model.sections) { section in
                                PanelTitle(section.folder.abbreviatingHome)
                                ForEach(section.rows) { row($0, path: $0.shortPath) }
                            }
                        } else {
                            ForEach(model.found) { row($0, path: $0.path) }
                        }
                    }
                    // Another list, or it would keep the rows that both have.
                    .id(model.text.isEmpty)
                    .padding(6)
                }
                .onChange(of: model.selection) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }
    }

    private var noRepositories: some View {
        let folders = model.list.folders
        let names = folders.map(\.abbreviatingHome).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return PanelNote(
            title: folders.isEmpty ? "Where are your projects?" : "No repositories in \(names)",
            text: folders.isEmpty
                ? "Choose the folder that holds them. Skein lists every repository in it."
                : "Create one, clone one, or choose the folder that holds your projects."
        ) {
            TextButton(title: "Choose Folder…", isMain: true, action: actions.chooseFolder)
        }
    }

    private func row(_ row: RepositoriesModel.Row, path: String) -> some View {
        RepositoryRow(row: row, path: path, isSelected: model.selection == row.id, actions: actions)
    }

    private func takes(_ command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown): model.move(by: 1)
        case #selector(NSResponder.moveUp): model.move(by: -1)
        case #selector(NSResponder.insertNewline): if let row = model.selected { actions.open(row.repository) }
        case #selector(NSResponder.cancelOperation) where !model.text.isEmpty: model.text = ""
        default: return false
        }
        return true
    }
}

/// One repository: where it is, its branch, what changed, and the next step.
private struct RepositoryRow: View {
    let row: RepositoriesModel.Row
    let path: String
    let isSelected: Bool
    let actions: RepositoriesView.Actions

    private var repository: GitRepository { row.repository }

    var body: some View {
        let pages = row.local.remote.flatMap { repository.service.pages(of: $0) }
        PanelRow(label: "Open \(repository.name)", isSelected: isSelected, height: 32, keepsActions: true) {
            actions.open(repository)
        } leading: {
            HostMark(kind: pages?.kind, size: 14).foregroundStyle(Color.brandMuted).frame(width: 22)
        } content: {
            Text("\(Text(path).foregroundStyle(Color.brandMuted))\(Text(repository.name).fontWeight(.medium))")
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            // A column without anything in it keeps its place.
            Group {
                HStack(spacing: 0) { branch; Spacer(minLength: 0) }.frame(width: 150)
                HStack(spacing: 0) { changes; Spacer(minLength: 0) }.frame(width: 96)
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Color.brandMuted)
        } actions: {
            HStack(spacing: 0) { Spacer(minLength: 0); next }
                .font(.system(size: 12).monospacedDigit())
                .frame(width: 150)
            MenuButton(menu: { NSMenu(menu) }) {
                IconButton(label: "More about \(repository.name)", symbol: "ellipsis", action: $0)
            }
        }
        .font(.system(size: 13))
        .help([
            row.id.abbreviatingHome, pages.map { "\($0.path) on \($0.name)" } ?? row.local.remote?.text ?? "Only on this Mac",
        ].joined(separator: "\n"))
        .contextMenu(menu)
    }

    @ViewBuilder private var branch: some View {
        if repository.isRead, repository.problem == nil {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 10)).accessibilityHidden(true)
                Text(repository.state.headName).truncationMode(.middle)
            }
        }
    }

    @ViewBuilder private var changes: some View {
        let count = repository.status.changes.count
        if !repository.status.conflicts.isEmpty {
            HStack(spacing: 5) {
                Alarm(size: 12)
                Text(GitRepository.count(repository.status.conflicts.count, "conflict")).foregroundStyle(Color.brandCoral)
            }
        } else if let operation = repository.state.operation {
            Text(operation.title).foregroundStyle(Color.brandCoral)
        } else if count > 0 {
            Text(GitRepository.count(count, "change")).foregroundStyle(Color.brandText)
        }
    }

    /// Only what has to be done. Most repositories need nothing, and a list of them says so by staying quiet.
    @ViewBuilder private var next: some View {
        if let problem = repository.problem {
            trouble(problem.title(), help: problem.advice() ?? problem.said)
        } else if repository.isBusy {
            NextStep(repository: repository) {}
        } else if let failed = repository.trouble {
            trouble(failed.short, help: [failed.title, failed.advice].compactMap(\.self).joined(separator: ". "))
        } else if repository.isRead, let label = SyncLabel(repository), !label.isQuiet {
            TextButton(title: label.title, symbol: label.symbol, help: label.help, size: .small) {
                repository.takeStep(publish: { actions.publish(repository) }, ask: actions.ask)
            }
        }
    }

    private func trouble(_ text: String, help: String) -> some View {
        HStack(spacing: 5) {
            Alarm(size: 12)
            Text(text).foregroundStyle(Color.brandCoral)
        }
        .padding(.trailing, 6)
        .help(help)
    }

    private var menu: [[MenuAction]] {
        [[
            MenuAction("Open in a Workspace") { actions.open(repository) },
            MenuAction("Open in a New Tab") { actions.openTab(repository) },
        ]] + repository.menu { actions.publish(repository) }
    }
}
