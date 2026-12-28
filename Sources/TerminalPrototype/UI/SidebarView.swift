import SwiftUI

/// All workspaces with their terminals, so a waiting Claude session shows wherever it runs.
/// As a rail it keeps the symbols and numbers and leaves the names to the cards that open on hover.
struct SidebarView: View {
    let store: WorkspaceStore
    /// Asks for the folder of a new workspace. Without it there is no row for one.
    var chooseNewWorkspace: (() -> Void)?
    @State private var hoverCard = HoverCard()
    @State var drag = SidebarDrag()

    var body: some View {
        GeometryReader { geometry in
            let isRail = geometry.size.width < 120
            VStack(spacing: 0) {
                list(isRail: isRail)
                if let chooseNewWorkspace {
                    NewWorkspaceRow(
                        isRail: isRail, chooseFolder: chooseNewWorkspace, startBlank: store.addBlankWorkspace
                    )
                    .padding(.horizontal, 8)
                    // On one line with the bar at the bottom of the window.
                    .frame(height: GitBar.height)
                    .padding(.top, 4)
                }
            }
            .background { WindowHandle() }
        }
        .foregroundStyle(Color.brandText)
    }

    private func list(isRail: Bool) -> some View {
        GeometryReader { geometry in
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: isRail ? 12 : 20) {
                        ForEach(store.workspaces) { workspace in
                            WorkspaceSection(
                                store: store, workspace: workspace, isRail: isRail, hoverCard: hoverCard, drag: drag
                            )
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .moves(with: store.workspaces.map(Shown.init))
                    .overlay(alignment: .top) { SidebarDropLine(drag: drag) }
                    .coordinateSpace(.named(SidebarDrag.space))
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { drag.width = $0 }
                    .frame(minHeight: geometry.size.height, alignment: .top)
                    .background { WindowHandle() }
                }
                // With a mouse, the bar would stay and take its width from the names.
                .scrollIndicators(isRail || NSScroller.preferredScrollerStyle == .legacy ? .never : .automatic)
                .scrollBounceBehavior(.basedOnSize)
                // A new workspace comes last, which can be out of view.
                .onChange(of: store.workspaces.count) { before, now in
                    if now > before { scroller.scrollTo(store.active.id) }
                }
            }
        }
    }

    /// Changes when rows come, go, fold away or get a second line.
    private struct Shown: Equatable {
        let id: UUID
        let news: String?
        let rows: [UUID]
        let rowsWithStatus: [UUID]

        init(_ workspace: Workspace) {
            let panes = workspace.isFolded ? [] : workspace.panes
            id = workspace.id
            news = workspace.isFolded ? workspace.news : nil
            rows = panes.map(\.id)
            rowsWithStatus = panes.filter { $0.statusText() != nil }.map(\.id)
        }
    }
}

/// Moves the window like its title bar. Lies behind the rows, so it only gets what they leave empty.
private struct WindowHandle: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { HandleView() }
    func updateNSView(_: NSView, context _: Context) {}

    private final class HandleView: NSView {
        /// A window in the background moves at once too.
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}

/// Stays at the bottom while the workspaces scroll.
private struct NewWorkspaceRow: View {
    let isRail: Bool
    let chooseFolder: () -> Void
    let startBlank: () -> Void

    var body: some View {
        HoverMenuRow(verticalPadding: 4) {
            Button("Choose Folder…", action: chooseFolder)
            Button("Start Blank", action: startBlank)
        } content: {
            Image(systemName: "plus")
                .font(.system(size: 13))
                .frame(width: 16, height: 16)
                .frame(maxWidth: isRail ? .infinity : nil)
            if !isRail { Text("New Workspace").font(.system(size: 12)).lineLimit(1) }
        }
        .foregroundStyle(Color.brandMuted)
        .help(isRail ? "New Workspace" : "")
        .accessibilityLabel("New Workspace")
    }
}

private struct WorkspaceSection: View {
    let store: WorkspaceStore
    let workspace: Workspace
    let isRail: Bool
    let hoverCard: HoverCard
    let drag: SidebarDrag
    @State private var isHovered = false
    @State private var isFoldHovered = false
    @State private var lastRowClick: (time: Date, pane: UUID)?

    private var isOpen: Bool { store.active === workspace }
    private var isFolded: Bool { workspace.isFolded && !workspace.panes.isEmpty }
    private var showsField: Bool { (workspace.isRenaming || workspace.offeredName != nil) && !isRail }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsField {
                RenameField(
                    label: "Workspace name", name: workspace.offeredName ?? workspace.name,
                    placeholder: store.proposedName(for: workspace), isOffer: workspace.offeredName != nil
                ) { name, isKeyboardFree in
                    // A click elsewhere is no yes to an offered name.
                    if let name, isKeyboardFree || name != workspace.offeredName { store.rename(workspace, to: name) }
                    workspace.isRenaming = false
                    workspace.offeredName = nil
                    if isKeyboardFree { store.active.focusedPane?.session.focus() }
                }
                .padding(.leading, 26)
                .padding(.trailing, 4)
                .padding(.vertical, 10)
                // The field gave up the keyboard, so it goes at once.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            } else {
                header
                    .draggable(as: .workspace(workspace.id), workspace.id, with: drag, in: store)
            }
            if !isFolded {
                ForEach(workspace.panesByTab, id: \.first?.id) { panes in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(panes) { pane in
                            if pane.isRenaming, !isRail { nameField(for: pane) } else { row(for: pane) }
                        }
                    }
                    .modifier(SplitFrame(count: panes.count))
                    .draggable(as: .tab(panes[0].id), panes[0].id, with: drag, in: store)
                }
            }
        }
        .fades(with: showsField)
    }

    /// The digit that opens a terminal together with Command.
    private func number(of pane: Pane) -> Int? {
        store.panes.firstIndex { $0 === pane }.flatMap { $0 < 9 ? $0 + 1 : nil }
    }

    private func row(for pane: Pane) -> some View {
        PaneRow(
            pane: pane,
            title: pane.title(below: workspace.folder),
            isSelected: isOpen && workspace.focusedPaneID == pane.id,
            number: number(of: pane),
            hasNumbers: workspace.panes.first.flatMap(number) != nil,
            isRail: isRail,
            select: { click(on: pane) }
        )
        .hoverCard(hoverCard) { TerminalCard(pane: pane) }
        .contextMenu {
            if !isRail {
                Button("Rename") { pane.isRenaming = true }
                Divider()
            }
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

    /// The second click of a double-click renames.
    private func click(on pane: Pane) {
        if !isRail, let lastRowClick, lastRowClick.pane == pane.id,
           -lastRowClick.time.timeIntervalSinceNow < NSEvent.doubleClickInterval {
            self.lastRowClick = nil
            pane.isRenaming = true
        } else {
            lastRowClick = (.now, pane.id)
            store.focus(pane)
        }
    }

    private func nameField(for pane: Pane) -> some View {
        RenameField(
            label: "Terminal name", name: pane.displayTitle, placeholder: pane.automaticTitle
        ) { name, isKeyboardFree in
            if let name { pane.rename(to: name) }
            pane.isRenaming = false
            if isKeyboardFree { store.active.focusedPane?.session.focus() }
        }
        .padding(.leading, 26)
        .padding(.trailing, 4)
        // As high as a row, so the rows below stay where they are.
        .frame(height: 28)
    }

    private var header: some View {
        HoverRow(isSelected: isOpen && (isFolded || workspace.panes.isEmpty), action: { store.openOrFold(workspace) }) {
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
                // The fold button lies above it.
                Color.clear.frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isOpen ? Color.brandText : .brandMuted)
                    if isFolded, let news = workspace.news {
                        Text(news)
                            .font(.system(size: 11, weight: isStuck ? .medium : .regular))
                            .foregroundStyle(isStuck ? Color.brandCoral : .brandMuted)
                    } else if store.services.settings.shows(.folderPaths) {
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
        .overlay(alignment: .leading) {
            if !isRail { foldButton.padding(.leading, 4) }
        }
        .overlay(alignment: .trailing) {
            if isHovered, !isRail {
                IconButton(label: "New Terminal", symbol: "plus", action: addTerminal).padding(.trailing, 4)
            }
        }
        .fades(with: [isHovered, isOpen])
        .onHover { isHovered = $0 }
        .hoverCard(hoverCard) { WorkspaceCard(workspace: workspace, settings: store.services.settings) }
        .contextMenu {
            Button("New Terminal", action: addTerminal)
            Divider()
            if !isRail { Button("Rename") { workspace.isRenaming = true } }
            Button("Choose Folder…", action: chooseFolder)
            let others = store.otherWindows?() ?? []
            if !others.isEmpty {
                Menu("Move to Window") {
                    // A window has no name, so it is called after the workspace that is open in it.
                    ForEach(others, id: \.active.id) { other in
                        Button(other.active.name) { store.moveToWindow?(workspace, other) }
                    }
                    if store.workspaces.count > 1 {
                        Divider()
                        Button("New Window") { store.moveToWindow?(workspace, nil) }
                    }
                }
            } else if store.workspaces.count > 1 {
                Button("Move to New Window") { store.moveToWindow?(workspace, nil) }
            }
            if store.workspaces.count > 1 {
                Divider()
                Button("Close Workspace") { store.close(workspace, askingIn: NSApp.mainWindow) }
            }
        }
    }

    /// The icon, which turns into an arrow under the pointer. Folds a workspace without opening it.
    private var foldButton: some View {
        let hasTerminals = !workspace.panes.isEmpty
        let showsArrow = isHovered && hasTerminals
        let label = isFolded ? "Show Terminals" : "Fold Terminals"
        return Button { workspace.isFolded.toggle() } label: {
            ZStack {
                WorkspaceIcon(workspace: workspace, size: 20, letters: 1)
                    .opacity(showsArrow ? 0 : 1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(isFolded ? 0 : 90))
                    .foregroundStyle(isFoldHovered ? Color.brandText : .brandMuted)
                    .opacity(showsArrow ? 1 : 0)
            }
            .frame(width: IconButton.side, height: IconButton.side)
            .background(Color.brandText.opacity(showsArrow && isFoldHovered ? 0.08 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
            .fades(with: isFoldHovered)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isFoldHovered = $0 }
        .help(label)
        .accessibilityLabel("\(label) of \(workspace.name)")
        // Without terminals there is nothing to fold, and the click opens the workspace.
        .allowsHitTesting(hasTerminals)
        .accessibilityHidden(!hasTerminals)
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

    private func addTerminal() {
        store.addTab(to: workspace)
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
        var size: CGSize
        let offset: CGSize

        var animatableData: CGSize.AnimatableData {
            get { size.animatableData }
            set { size.animatableData = newValue }
        }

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
    let title: String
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
                    Text(title)
                        .font(.system(size: 13))
                        .truncationMode(pane.isNamedAfterFolder ? .head : .tail)
                    status
                }
                Spacer(minLength: 0)
                if let number { shortcut("⌘\(number)") }
            }
        }
        // Not with the text: a working session changes it all the time.
        .fades(with: pane.status?.phase)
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
            TimelineView(.periodic(from: pane.status?.since ?? .now, by: 60)) { context in
                Text(pane.statusText(at: context.date) ?? "")
                    .font(.system(size: 11, weight: pane.isStuck ? .medium : .regular))
                    .foregroundStyle(pane.isStuck ? Color.brandCoral : .brandMuted)
                    .contentTransition(.opacity)
            }
        }
    }

    private var description: String {
        let status = pane.isPaused ? "Continues when you open it" : pane.statusText(at: pane.status?.since ?? .now)
        return [title, status].compactMap(\.self).joined(separator: "\n")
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
