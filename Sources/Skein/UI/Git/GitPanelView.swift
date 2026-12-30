import SwiftUI

/// What the git panel asks the window for.
struct GitPanelActions {
    /// Opens a file of the repository in a new tab.
    let open: (GitChange) -> Void
    /// Opens a folder in a new tab.
    let openFolder: (String) -> Void
    let ask: (Question) -> Void
    /// The entries about the whole repository.
    let menu: () -> NSMenu
    /// Does the next step that brings both sides together.
    let sync: () -> Void
}

/// Shows one repository: what changed, its branches and its history. The list stays at the right end, so that the rows
/// keep their place under the pointer when a file or commit opens beside them.
struct GitPanelView: View {
    static let headerHeight: CGFloat = 40

    let model: GitPanelModel
    let actions: GitPanelActions
    /// Without the bar below it, the panel has the name of the repository and the next step itself.
    var isAlone = false

    var body: some View {
        HStack(spacing: 0) {
            if model.hasDetail {
                detail.frame(width: model.columns.detail).transition(.opacity)
                if !model.columns.isNarrow { Rectangle().fill(Color.brandHighlight).frame(width: 1) }
            }
            if !model.hasDetail || !model.columns.isNarrow { list.frame(width: model.columns.list) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .fades(with: model.detail)
        .panelSurface()
        .task(id: model.reading) { await model.read() }
    }

    private var list: some View {
        VStack(spacing: 0) {
            header
            PanelLine()
            if let trouble = model.trouble {
                TroubleBlock(trouble: trouble, hide: model.repository.dismiss).id(trouble.id)
                PanelLine()
            }
            if let problem = model.repository.problem {
                PanelNote(title: problem.title(host: model.repository.hostName), text: problem.advice() ?? "")
            } else if model.repository.isRead {
                page
            } else {
                Spacer()
            }
            if isAlone { footer }
        }
        .fades(with: model.trouble?.id)
    }

    @ViewBuilder private var footer: some View {
        PanelLine()
        HStack(spacing: 2) {
            if let notice = model.repository.notice { NoticeText(notice: notice).padding(.leading, 6) }
            Spacer(minLength: 8)
            NextStep(repository: model.repository, action: actions.sync)
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Color.brandMuted)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 34)
        .fades(with: model.repository.notice?.id)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .changes: ChangesView(model: model, actions: actions)
        case .branches: BranchesView(model: model, actions: actions)
        case .history: HistoryView(model: model, actions: actions)
        case .request: RequestForm(model: model)
        }
    }

    @ViewBuilder private var detail: some View {
        if let file = model.file {
            FileDetail(change: file, model: model, actions: actions)
        } else if let commit = model.commit {
            CommitDetail(commit: commit, model: model, actions: actions).id(commit.id)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 2) {
            if model.page == .request {
                IconButton(label: "Back", symbol: "chevron.left") { model.page = .changes }
                Text("New \(model.repository.pages?.kind.requestName ?? "Request")")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.leading, 4)
            } else {
                ForEach(GitPanelModel.Page.tabs, id: \.self) { page in
                    PanelTab(
                        title: page.title, count: page == .changes ? model.repository.status.changes.count : 0,
                        isSelected: model.page == page
                    ) { model.page = page }
                }
            }
            Spacer(minLength: 8)
            if isAlone {
                Text(model.repository.name)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.brandMuted)
                    .truncationMode(.middle)
            }
            MenuButton(menu: actions.menu) { IconButton(label: "More", symbol: "ellipsis", action: $0) }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: Self.headerHeight)
    }
}

/// Something that did not work, with the reason and what to do. The words of git wait behind a click.
private struct TroubleBlock: View {
    let trouble: GitTrouble
    let hide: () -> Void
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Alarm()
                VStack(alignment: .leading, spacing: 3) {
                    Text(trouble.headline).font(.system(size: 12, weight: .medium))
                    if let advice = trouble.advice {
                        Text(advice).font(.system(size: 12)).foregroundStyle(Color.brandMuted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                // No higher than the line of text beside it.
                IconButton(label: "Hide", symbol: "xmark", action: hide)
                    .frame(height: 14)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            if showsAll {
                ScrollView {
                    Text(trouble.failure.said)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color.brandText.opacity(0.05), in: .rect(cornerRadius: 6))
                .padding(.leading, 20)
            }
            let hasMore = trouble.failure.said.contains("\n") || trouble.failure.reason != .other
            if !trouble.remedies.isEmpty || hasMore && !trouble.failure.said.isEmpty {
                HStack(spacing: 6) {
                    ForEach(trouble.remedies) { TextButton(title: $0.title, help: $0.help, action: $0.act) }
                    if hasMore, !trouble.failure.said.isEmpty {
                        TextButton(title: showsAll ? "Hide Details" : "Details", help: "What git said") { showsAll.toggle() }
                    }
                }
                .padding(.leading, 20)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
    }
}
