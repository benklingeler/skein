import SwiftUI

/// All workspaces with their terminals, so a waiting Claude session shows wherever it runs.
/// As a rail it keeps the symbols and numbers and leaves the names to the cards that open on hover.
struct SidebarView: View {
    let store: WorkspaceStore
    @State private var hoverCard = HoverCard()

    var body: some View {
        GeometryReader { geometry in
            let isRail = geometry.size.width < 120
            ScrollView {
                VStack(alignment: .leading, spacing: isRail ? 12 : 20) {
                    ForEach(store.workspaces) { workspace in
                        WorkspaceSection(store: store, workspace: workspace, isRail: isRail, hoverCard: hoverCard)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .scrollIndicators(isRail ? .never : .automatic)
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Color.brandText)
    }
}

private struct WorkspaceSection: View {
    let store: WorkspaceStore
    let workspace: Workspace
    let isRail: Bool
    let hoverCard: HoverCard
    @State private var isRenaming = false

    private var isOpen: Bool { store.active === workspace }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isRenaming, !isRail {
                RenameField(name: workspace.name) { name, isKeyboardFree in
                    if let name { store.rename(workspace, to: name) }
                    isRenaming = false
                    if isKeyboardFree { store.active.focusedPane?.session.focus() }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            } else {
                header
            }
            ForEach(workspace.panesByTab, id: \.first?.id) { panes in
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(panes) { row(for: $0) }
                }
                .modifier(SplitFrame(count: panes.count))
            }
        }
    }

    private func row(for pane: Pane) -> some View {
        PaneRow(
            pane: pane,
            isSelected: isOpen && workspace.focusedPaneID == pane.id,
            number: store.panes.firstIndex { $0 === pane }.flatMap { $0 < 9 ? $0 + 1 : nil },
            isRail: isRail,
            select: { store.focus(pane) }
        )
        .hoverCard(hoverCard) { TerminalCard(pane: pane) }
    }

    private var header: some View {
        HoverRow(isSelected: isOpen && workspace.panes.isEmpty, action: { store.open(workspace) }) {
            if isRail {
                Text(workspace.initials)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isOpen ? Color.brandText : .brandMuted)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isOpen ? Color.brandText : .brandMuted)
                    Text(workspace.folder.abbreviatingHome)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.brandMuted)
                        .truncationMode(.middle)
                }
            }
        }
        .lineLimit(1)
        .simultaneousGesture(TapGesture(count: 2).onEnded { if !isRail { isRenaming = true } })
        .hoverCard(hoverCard) { WorkspaceCard(workspace: workspace) }
        .accessibilityLabel(workspace.name)
        .contextMenu {
            if !isRail { Button("Rename") { isRenaming = true } }
            Button("Choose Folder…", action: chooseFolder)
            if store.workspaces.count > 1 {
                Divider()
                Button("Close Workspace", action: close)
            }
        }
    }

    private func close() {
        if !workspace.panes.isEmpty {
            let alert = NSAlert()
            let count = workspace.panes.count
            alert.messageText = "Close \(workspace.name)?"
            alert.informativeText = count == 1
                ? "Its terminal and what runs in it will be closed."
                : "Its \(count) terminals and what runs in them will be closed."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        store.close(workspace)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = URL(filePath: workspace.folder)
        panel.prompt = "Choose"
        panel.message = "New terminals in \(workspace.name) start in this folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        workspace.folder = url.path
    }
}

/// One outline around the terminals that share a tab, as they share the window.
private struct SplitFrame: ViewModifier {
    let count: Int

    func body(content: Content) -> some View {
        let isSplit = count > 1
        content
            .background {
                if isSplit {
                    RoundedRectangle(cornerRadius: 11).strokeBorder(Color.brandLine).padding(-3)
                }
            }
            .padding(.vertical, isSplit ? 4 : 0)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(isSplit ? "Split with \(count) terminals" : "")
    }
}

private struct PaneRow: View {
    let pane: Pane
    let isSelected: Bool
    let number: Int?
    let isRail: Bool
    let select: () -> Void

    var body: some View {
        HoverRow(isSelected: isSelected, action: select) {
            if isRail {
                VStack(spacing: 2) {
                    StatusGlyph(pane: pane)
                    if let number { shortcut("\(number)") }
                }
                .frame(maxWidth: .infinity)
            } else {
                StatusGlyph(pane: pane)
                VStack(alignment: .leading, spacing: 1) {
                    Text(pane.displayTitle)
                        .font(.system(size: 13))
                        .truncationMode(pane.title.isEmpty ? .head : .tail)
                    status
                }
                Spacer(minLength: 0)
                if let number { shortcut("⌘\(number)") }
            }
        }
        .lineLimit(1)
        .accessibilityLabel(description)
    }

    private func shortcut(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color.brandMuted)
            .fixedSize()
    }

    @ViewBuilder private var status: some View {
        if let agent = pane.agent {
            TimelineView(.periodic(from: agent.since, by: 60)) { context in
                Text(agent.label(at: context.date))
                    .font(.system(size: 11, weight: agent.isStuck ? .medium : .regular))
                    .foregroundStyle(agent.isStuck ? Color.brandCoral : .brandMuted)
            }
        } else if pane.isPaused {
            Text("Paused")
                .font(.system(size: 11))
                .foregroundStyle(Color.brandMuted)
        }
    }

    private var description: String {
        if let agent = pane.agent { return "\(pane.displayTitle)\n\(agent.label)" }
        return pane.isPaused ? "\(pane.displayTitle)\nContinues when you open it" : pane.displayTitle
    }
}

private extension Workspace {
    /// "Client work" becomes "CW", "Workspace 2" becomes "W2".
    var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

extension Pane {
    var displayTitle: String { title.isEmpty ? directory.abbreviatingHome : title }
}

extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}
