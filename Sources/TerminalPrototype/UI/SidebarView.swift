import SwiftUI

/// All workspaces with their terminals, so a waiting Claude session shows wherever it runs.
/// As a rail it keeps the symbols and numbers and leaves the names to the cards that open on hover.
struct SidebarView: View {
    let store: WorkspaceStore
    @State private var hoverCard = HoverCard()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: shownRows)
            }
            .scrollIndicators(isRail ? .never : .automatic)
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Color.brandText)
    }

    /// Changes when rows come, go or fold away.
    private var shownRows: [[UUID]] {
        store.workspaces.map { [$0.id] + ($0.isFolded ? [] : $0.panes.map(\.id)) }
    }
}

private struct WorkspaceSection: View {
    let store: WorkspaceStore
    let workspace: Workspace
    let isRail: Bool
    let hoverCard: HoverCard
    @State private var isRenaming = false
    @State private var isHovered = false
    @State private var lastClick: (time: Date, wasFolded: Bool)?

    private var isOpen: Bool { store.active === workspace }
    private var isFolded: Bool { workspace.isFolded && !workspace.panes.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isRenaming || workspace.offeredName != nil, !isRail {
                RenameField(
                    name: workspace.offeredName ?? workspace.name, placeholder: store.proposedName(for: workspace)
                ) { name, isKeyboardFree in
                    // A click elsewhere is no yes to an offered name.
                    if let name, isKeyboardFree || name != workspace.offeredName { store.rename(workspace, to: name) }
                    isRenaming = false
                    workspace.offeredName = nil
                    if isKeyboardFree { store.active.focusedPane?.session.focus() }
                }
                .padding(.leading, 26)
                .padding(.trailing, 4)
                .padding(.vertical, 10)
            } else {
                header
            }
            if !isFolded {
                ForEach(workspace.panesByTab, id: \.first?.id) { panes in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(panes) { row(for: $0) }
                    }
                    .modifier(SplitFrame(count: panes.count))
                }
            }
        }
    }

    /// The digit that opens a terminal together with Command.
    private func number(of pane: Pane) -> Int? {
        store.panes.firstIndex { $0 === pane }.flatMap { $0 < 9 ? $0 + 1 : nil }
    }

    private func row(for pane: Pane) -> some View {
        PaneRow(
            pane: pane,
            isSelected: isOpen && workspace.focusedPaneID == pane.id,
            number: number(of: pane),
            hasNumbers: workspace.panes.first.flatMap(number) != nil,
            isRail: isRail,
            select: { store.focus(pane) }
        )
        .hoverCard(hoverCard) { TerminalCard(pane: pane) }
        .contextMenu {
            Button("Show Folder in Finder") {
                NSWorkspace.shared.open(URL(filePath: pane.directory, directoryHint: .isDirectory))
            }
            Button("Copy Folder Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(pane.directory, forType: .string)
            }
            Divider()
            Button("Close Terminal") { store.close(pane, askingIn: NSApp.mainWindow) }
        }
    }

    private var header: some View {
        HoverRow(isSelected: isOpen && (isFolded || workspace.panes.isEmpty), action: click) {
            if isRail {
                WorkspaceIcon(workspace: workspace, size: 28, letters: 2)
                    .modifier(Badge(isShown: isFolded) {
                        if let pane = workspace.stuckPanes.first ?? workspace.newlyFinishedPanes.first {
                            StatusGlyph(pane: pane)
                        } else {
                            count
                        }
                    })
                    .frame(maxWidth: .infinity)
            } else {
                // The arrow says what a click does, so it shows only under the pointer.
                let showsArrow = isHovered && !workspace.panes.isEmpty
                ZStack {
                    WorkspaceIcon(workspace: workspace, size: 20, letters: 1)
                        .opacity(showsArrow ? 0 : 1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isFolded ? 0 : 90))
                        .foregroundStyle(Color.brandMuted)
                        .opacity(showsArrow ? 1 : 0)
                }
                .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isOpen ? Color.brandText : .brandMuted)
                    if isFolded, let news = workspace.news {
                        Text(news)
                            .font(.system(size: 11, weight: isStuck ? .medium : .regular))
                            .foregroundStyle(isStuck ? Color.brandCoral : .brandMuted)
                    } else {
                        Text(workspace.folder.abbreviatingHome)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.brandMuted)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                // The button that shows on hover takes the place of the count.
                count
                    .opacity(isFolded && !isHovered ? 1 : 0)
                    .frame(minWidth: 16, alignment: .trailing)
            }
        }
        .lineLimit(1)
        .accessibilityLabel(description)
        .overlay(alignment: .trailing) {
            if isHovered, !isRail {
                IconButton(label: "New Terminal", symbol: "plus", action: addTerminal).padding(.trailing, 4)
            }
        }
        .onHover { isHovered = $0 }
        .hoverCard(hoverCard) { WorkspaceCard(workspace: workspace) }
        .contextMenu {
            Button("New Terminal", action: addTerminal)
            Divider()
            if !isRail { Button("Rename") { isRenaming = true } }
            Button("Choose Folder…", action: chooseFolder)
            if store.workspaces.count > 1 {
                Divider()
                Button("Close Workspace", action: close)
            }
        }
    }

    private var isStuck: Bool { !workspace.stuckPanes.isEmpty }

    private var count: some View {
        Text("\(workspace.panes.count)")
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color.brandMuted)
            .fixedSize()
    }

    private var description: String {
        guard isFolded else { return workspace.name }
        let count = workspace.panes.count
        return [workspace.name, "Folded, \(count) terminal\(count == 1 ? "" : "s")", workspace.news]
            .compactMap(\.self).joined(separator: "\n")
    }

    /// The second click of a double-click renames and takes back what the first one folded.
    private func click() {
        if !isRail, let lastClick, -lastClick.time.timeIntervalSinceNow < NSEvent.doubleClickInterval {
            self.lastClick = nil
            workspace.isFolded = lastClick.wasFolded
            isRenaming = true
        } else {
            lastClick = (.now, workspace.isFolded)
            store.openOrFold(workspace)
        }
    }

    private func addTerminal() {
        store.addTab(to: workspace)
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
        Task {
            await store.changeFolder(of: workspace, to: url.path)
            // The rail has no room for the field.
            if isRail { workspace.offeredName = nil }
        }
    }
}

/// A small sign on the lower right corner, with a gap cut around it so that it stays readable on any icon.
private struct Badge<Sign: View>: ViewModifier {
    let isShown: Bool
    @ViewBuilder let sign: Sign

    private static var size: CGSize { CGSize(width: 16, height: 16) }
    private static var offset: CGSize { CGSize(width: 7, height: 5) }

    func body(content: Content) -> some View {
        content
            .mask(Gap(size: isShown ? Self.size : .zero, offset: Self.offset).fill(style: FillStyle(eoFill: true)))
            .overlay(alignment: .bottomTrailing) {
                if isShown { sign.frame(width: Self.size.width, height: Self.size.height).offset(Self.offset) }
            }
    }

    /// Everything but the place of the sign and 2 points around it.
    private nonisolated struct Gap: Shape {
        let size: CGSize
        let offset: CGSize

        func path(in rect: CGRect) -> Path {
            var path = Path(rect)
            guard size != .zero else { return path }
            let sign = CGRect(
                x: rect.maxX - size.width + offset.width, y: rect.maxY - size.height + offset.height,
                width: size.width, height: size.height
            ).insetBy(dx: -2, dy: -2)
            // Only the part on the icon: what lies outside would be filled.
            path.addPath(Path(roundedRect: sign, cornerRadius: 10).intersection(path))
            return path
        }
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
    /// Whether any terminal of the workspace has a number.
    let hasNumbers: Bool
    let isRail: Bool
    let select: () -> Void

    var body: some View {
        HoverRow(isSelected: isSelected, action: select) {
            if isRail {
                HStack(spacing: 4) {
                    StatusGlyph(pane: pane)
                    // The terminals after the ninth have none, but their symbols stay below the others.
                    if hasNumbers { shortcut(number.map(String.init) ?? "").frame(width: 7) }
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
            .foregroundStyle(isRail && pane.isStuck ? Color.brandCoral : .brandMuted)
            .fixedSize()
    }

    @ViewBuilder private var status: some View {
        if pane.statusText() != nil {
            TimelineView(.periodic(from: pane.agent?.since ?? .now, by: 60)) { context in
                Text(pane.statusText(at: context.date) ?? "")
                    .font(.system(size: 11, weight: pane.isStuck ? .medium : .regular))
                    .foregroundStyle(pane.isStuck ? Color.brandCoral : .brandMuted)
            }
        }
    }

    private var description: String {
        let status = pane.isPaused ? "Continues when you open it" : pane.statusText(at: pane.agent?.since ?? .now)
        return [pane.displayTitle, status].compactMap(\.self).joined(separator: "\n")
    }
}

extension Workspace {
    var stuckPanes: [Pane] { panes.filter(\.isStuck) }

    var newlyFinishedPanes: [Pane] {
        panes.filter { $0.agent?.phase == .finished && $0.agent?.isSeen == false }
    }

    /// What a folded workspace says about its terminals: first what needs the user, then what is finished.
    var news: String? {
        let stuck = stuckPanes.count
        if stuck > 0 { return stuck == 1 ? "1 needs you" : "\(stuck) need you" }
        let finished = newlyFinishedPanes.count
        return finished > 0 ? "\(finished) finished" : nil
    }
}

extension Pane {
    var displayTitle: String { title.isEmpty ? directory.abbreviatingHome : title }
}

extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}
