import SwiftUI

/// Both workspaces with all their panes, so a waiting Claude session shows wherever it runs.
struct SidebarView: View {
    let store: WorkspaceStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(store.workspaces) { workspace in
                    WorkspaceSection(store: store, workspace: workspace)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct WorkspaceSection: View {
    let store: WorkspaceStore
    let workspace: Workspace
    @State private var isRenaming = false

    private var isOpen: Bool { store.active === workspace }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            ForEach(workspace.panes) { pane in
                PaneRow(
                    pane: pane,
                    isSelected: isOpen && workspace.focusedPaneID == pane.id,
                    shortcut: store.panes.firstIndex { $0 === pane }.flatMap { $0 < 9 ? "⌘\($0 + 1)" : nil },
                    select: { store.focus(pane) }
                )
            }
        }
    }

    @ViewBuilder private var header: some View {
        if isRenaming {
            RenameField(name: workspace.name) { name in
                if let name { store.rename(workspace, to: name) }
                isRenaming = false
            }
        } else {
            HoverRow(isSelected: isOpen && workspace.panes.isEmpty, action: { store.open(workspace) }) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOpen ? .primary : .secondary)
                    Text(workspace.folder.abbreviatingHome)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .help("\(workspace.name)\n\(workspace.folder.abbreviatingHome)")
            .contextMenu {
                Button("Rename") { isRenaming = true }
                Button("Choose Folder…", action: chooseFolder)
            }
        }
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

private struct RenameField: View {
    @State var name: String
    let finish: (String?) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Workspace name", text: $name)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit { finish(name) }
            .onExitCommand { finish(nil) }
            .onChange(of: isFocused) { _, focused in
                if !focused { finish(name) }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
    }
}

private struct PaneRow: View {
    let pane: Pane
    let isSelected: Bool
    let shortcut: String?
    let select: () -> Void

    var body: some View {
        HoverRow(isSelected: isSelected, action: select) {
            StatusSymbol(agent: pane.agent, isPaused: pane.isPaused)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(pane.displayTitle)
                    .font(.system(size: 13))
                    .truncationMode(pane.title.isEmpty ? .head : .tail)
                if let agent = pane.agent {
                    StatusText(agent: agent)
                } else if pane.isPaused {
                    Text("Paused")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let shortcut {
                Text(shortcut)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .help(pane.isPaused ? "\(pane.displayTitle)\nContinues when you open it" : pane.displayTitle)
    }
}

private struct StatusSymbol: View {
    let agent: AgentStatus?
    let isPaused: Bool

    var body: some View {
        if let agent {
            if agent.phase == .working {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: agent.symbol)
                    .foregroundStyle(agent.color)
            }
        } else if isPaused {
            Image(systemName: "pause.circle")
                .foregroundStyle(.secondary)
        } else {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
    }
}

private struct StatusText: View {
    let agent: AgentStatus

    var body: some View {
        TimelineView(.periodic(from: agent.since, by: 60)) { context in
            Text(text(at: context.date))
                .font(.system(size: 11))
                .foregroundStyle(agent.needsAttention ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        }
    }

    private func text(at date: Date) -> String {
        let minutes = Int(date.timeIntervalSince(agent.since) / 60)
        guard minutes > 0, agent.phase != .idle else { return agent.label }
        let age = minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h"
        return "\(agent.label), \(age)"
    }
}

/// A row whose whole area is clickable.
private struct HoverRow<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(isSelected ? 0.1 : isHovered ? 0.05 : 0), in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension AgentStatus {
    var label: String {
        switch phase {
        case .idle: "Ready"
        case .working: "Working"
        case let .waiting(.permission(tool)): "Allow \(Self.toolLabel(tool))?"
        case .waiting(.question): "Has a question"
        case .waiting(.plan): "Plan to review"
        case .waiting(.input): "Needs your input"
        case .finished: "Finished"
        case let .failed(reason): reason
        }
    }

    /// "mcp__calendar__list_events" becomes "list_events".
    private static func toolLabel(_ tool: String) -> String {
        tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").last ?? tool : tool
    }

    fileprivate var symbol: String {
        switch phase {
        case .idle, .working: "circle"
        case .waiting: "hand.raised.fill"
        case .finished: isSeen ? "checkmark.circle" : "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    fileprivate var color: Color {
        switch phase {
        case .idle, .working: .secondary
        case .waiting: .orange
        case .finished: isSeen ? .secondary : .green
        case .failed: .red
        }
    }
}

extension Pane {
    var displayTitle: String { title.isEmpty ? directory.abbreviatingHome : title }
}

extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}
