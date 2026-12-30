import SwiftUI

/// What changed in a file since the last commit.
struct FileDetail: View {
    let change: GitChange
    let model: GitPanelModel
    let actions: GitPanelActions
    @State private var diff: GitDiff?
    @State private var isRead = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                FileName(change: change).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                if let diff { DiffCount(diff: diff) }
                if change.canOpen {
                    IconButton(label: "Open", symbol: "arrow.up.forward.square") { actions.open(change) }
                }
                IconButton(label: "Close", symbol: "xmark") { model.detail = nil }
            }
            .lineLimit(1)
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: GitPanelView.headerHeight)
            .help(change.summary)
            PanelLine()
            if let diff {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) { DiffLines(diff: diff) }.padding(.vertical, 6)
                }
                .id(change.id)
            } else if isRead {
                PanelNote(title: change.isFolder ? "A folder with many new files" : "Git has nothing to show here")
            } else {
                Spacer()
            }
        }
        // Again after each look at the folder: the file can have changed once more.
        .task(id: [change.id, "\(model.repository.looks)"]) {
            let new = change.isFolder ? nil : await model.repository.diff(of: change)
            guard !Task.isCancelled else { return }
            if diff != new { diff = new }
            isRead = true
        }
    }
}
