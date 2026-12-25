import SwiftUI

/// Moves tabs and workspaces in the sidebar with the pointer.
@Observable
final class SidebarDrag {
    enum Item: Equatable {
        /// By any of its terminals.
        case tab(UUID)
        case workspace(UUID)
    }

    /// Where the item would go, with the height of the line that shows it.
    struct Slot: Equatable {
        let y: CGFloat
        let workspace: UUID?
        /// The terminal or workspace after it. Nil at the end.
        let before: UUID?
    }

    struct Section {
        let workspace: UUID
        /// The first terminal of each tab that shows.
        let tabs: [UUID]
    }

    nonisolated static let space = "sidebar"

    private(set) var item: Item?
    /// Nil while the pointer is outside the sidebar.
    private(set) var slot: Slot?
    /// Where the rows are, by the first terminal of a tab and by workspace.
    @ObservationIgnored var frames: [UUID: CGRect] = [:]
    @ObservationIgnored var width: CGFloat = 0

    func move(_ item: Item, to point: CGPoint, in sections: [Section]) {
        if item != self.item { self.item = item }
        let slot = 0 ... width ~= point.x ? slot(at: point.y, in: sections) : nil
        if slot != self.slot { self.slot = slot }
    }

    func end() -> (item: Item, slot: Slot)? {
        defer { cancel() }
        return item.flatMap { item in slot.map { (item, $0) } }
    }

    func cancel() {
        if item != nil { item = nil }
        if slot != nil { slot = nil }
    }

    private func slot(at y: CGFloat, in sections: [Section]) -> Slot? {
        let slots = switch item {
        case .tab: tabSlots(in: sections)
        case .workspace: workspaceSlots(in: sections)
        case nil: [Slot]()
        }
        return slots.min { abs($0.y - y) < abs($1.y - y) }
    }

    private func tabSlots(in sections: [Section]) -> [Slot] {
        sections.flatMap { section -> [Slot] in
            guard let header = frames[section.workspace] else { return [] }
            var slots = [Slot(y: header.maxY + 1, workspace: section.workspace, before: section.tabs.first)]
            for (index, tab) in section.tabs.enumerated() {
                guard let frame = frames[tab] else { continue }
                let next = section.tabs.indices.contains(index + 1) ? section.tabs[index + 1] : nil
                slots.append(Slot(y: frame.maxY + 1, workspace: section.workspace, before: next))
            }
            return slots
        }
    }

    private func workspaceSlots(in sections: [Section]) -> [Slot] {
        var slots = sections.compactMap { section in
            frames[section.workspace].map { Slot(y: $0.minY - 3, workspace: nil, before: section.workspace) }
        }
        if let last = sections.last, let end = frames[last.tabs.last ?? last.workspace] {
            slots.append(Slot(y: end.maxY + 3, workspace: nil, before: nil))
        }
        return slots
    }
}

extension WorkspaceStore {
    /// Only the tabs that show count: a folded workspace takes a tab at its end.
    var dragSections: [SidebarDrag.Section] {
        workspaces.map { workspace in
            .init(workspace: workspace.id, tabs: workspace.isFolded ? [] : workspace.tabs.compactMap(\.tree.paneIDs.first))
        }
    }

    func drop(_ item: SidebarDrag.Item, at slot: SidebarDrag.Slot) {
        switch item {
        case let .tab(pane):
            guard let target = workspaces.first(where: { $0.id == slot.workspace }) else { return }
            moveTab(of: pane, to: target, before: slot.before)
        case let .workspace(id):
            guard let workspace = workspaces.first(where: { $0.id == id }) else { return }
            move(workspace, before: workspaces.first { $0.id == slot.before })
        }
    }
}

struct SidebarDropLine: View {
    let drag: SidebarDrag

    var body: some View {
        if let slot = drag.slot {
            Capsule()
                .fill(Color.brandText)
                .frame(height: 2)
                .padding(.horizontal, 12)
                .offset(y: slot.y - 1)
                .allowsHitTesting(false)
        }
    }
}

/// Lets the user drag a row. The row stays where it is, faint, and a line shows where it would go.
private struct DraggedRow: ViewModifier {
    let item: SidebarDrag.Item
    let id: UUID
    let drag: SidebarDrag
    let store: WorkspaceStore
    /// Also ends when something else stops the drag, such as another app that comes to the front.
    @GestureState private var isDragged = false

    func body(content: Content) -> some View {
        content
            .opacity(drag.item == item ? 0.4 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDrag.space)) } action: { drag.frames[id] = $0 }
            // Before the button in the row, which would take the drag for a click.
            .highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDrag.space))
                    .updating($isDragged) { _, isDragged, _ in isDragged = true }
                    .onChanged { drag.move(item, to: $0.location, in: store.dragSections) }
                    .onEnded { _ in
                        if let (item, slot) = drag.end() { store.drop(item, at: slot) }
                    }
            )
            .onChange(of: isDragged) { if !isDragged { stop() } }
            .onDisappear(perform: stop)
    }

    private func stop() {
        if drag.item == item { drag.cancel() }
    }
}

extension View {
    func draggable(as item: SidebarDrag.Item, _ id: UUID, with drag: SidebarDrag, in store: WorkspaceStore) -> some View {
        modifier(DraggedRow(item: item, id: id, drag: drag, store: store))
    }
}
