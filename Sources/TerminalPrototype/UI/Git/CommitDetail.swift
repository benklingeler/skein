import SwiftUI

/// The message of a commit and the files it changed.
struct CommitDetail: View {
    let commit: GitCommit
    let model: GitPanelModel
    let actions: GitPanelActions
    @State private var files: [GitChange]?

    /// More files than this stay closed, so that the list can be seen.
    private static let openFiles = 4

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if model.columns.isNarrow {
                    IconButton(label: "Back", symbol: "chevron.left") { model.detail = nil }
                }
                BarButton(help: "Copy the hash") { NSPasteboard.copy(commit.hash) } label: {
                    Text(commit.shortHash).font(.system(size: 12, design: .monospaced))
                    Image(systemName: "document.on.document").font(.system(size: 10))
                }
                .foregroundStyle(Color.brandMuted)
                Spacer(minLength: 8)
                MenuButton(menu: { NSMenu([[MenuAction]].commit(commit, model: model, ask: actions.ask)) }) {
                    IconButton(label: "More about this commit", symbol: "ellipsis", action: $0)
                }
                if !model.columns.isNarrow { IconButton(label: "Close", symbol: "xmark") { model.detail = nil } }
            }
            .padding(.horizontal, 8)
            .frame(height: GitPanelView.headerHeight)
            PanelLine()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    message
                    if let files {
                        PanelTitle(GitRepository.count(files.count, "file"), inset: 14)
                        ForEach(files) { file in
                            CommitFile(
                                change: file, commit: commit, repository: model.repository, isOpen: files.count <= Self.openFiles
                            )
                        }
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .task {
            let found = await model.repository.files(in: commit)
            if !Task.isCancelled { files = found }
        }
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(commit.subject).font(.system(size: 14, weight: .medium))
            if !commit.body.isEmpty { Text(commit.body).font(.system(size: 12)) }
            let date = commit.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .interface))
            Text("\(commit.author.name), \(date)")
                .font(.system(size: 12))
                .foregroundStyle(Color.brandMuted)
                .help(commit.author.email)
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A file of a commit. Its lines are read when it opens.
private struct CommitFile: View {
    let change: GitChange
    let commit: GitCommit
    let repository: GitRepository
    @State var isOpen: Bool
    @State private var diff: GitDiff?

    var body: some View {
        PanelRow(label: change.summary) { isOpen.toggle() } leading: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.brandMuted)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: 14)
                .accessibilityHidden(true)
        } content: {
            FileName(change: change)
            Spacer(minLength: 6)
            if let word = change.word { Text(word).font(.system(size: 11)).foregroundStyle(Color.brandMuted).fixedSize() }
            if let diff { DiffCount(diff: diff) }
        } actions: {}
            .font(.system(size: 12))
            .help(change.summary)
            .moves(with: isOpen)
            .padding(.horizontal, 6)
            .task(id: isOpen) {
                if isOpen, diff == nil { diff = await repository.diff(of: change, in: commit) }
            }
        if isOpen, let diff { DiffLines(diff: diff) }
    }
}
