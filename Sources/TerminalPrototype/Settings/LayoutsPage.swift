import SwiftUI

struct LayoutsPage: View {
    @Bindable var store: LayoutStore
    @State private var removed: SavedLayout?

    var body: some View {
        Form {
            Section {
                ForEach(store.layouts) { row($0) }
                if store.layouts.isEmpty {
                    Text("A layout opens a workspace with its tabs, splits and commands. Shell > Save Workspace as Layout "
                        + "keeps the one that you are in.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $store.draft) { layout in
            LayoutEditor(layout: layout, isNew: !store.layouts.contains { $0.id == layout.id }) {
                store.save($0)
                store.draft = nil
            } cancel: {
                store.draft = nil
            }
        }
        .confirmationDialog(
            "Delete the layout “\(removed?.name ?? "")”?",
            isPresented: Binding(get: { removed != nil }, set: { if !$0 { removed = nil } }), presenting: removed
        ) { layout in
            Button("Delete", role: .destructive) { store.remove(layout.id) }
        }
    }

    private func row(_ layout: SavedLayout) -> some View {
        LabeledContent {
            HStack(spacing: 2) {
                IconButton(label: "Edit \(layout.name)", symbol: "pencil") { store.draft = layout }
                IconButton(label: "Delete \(layout.name)", symbol: "trash") { removed = layout }
            }
        } label: {
            Text(layout.name).lineLimit(1)
            Text(layout.summary).lineLimit(1)
        }
    }
}

struct LayoutEditor: View {
    @State var layout: SavedLayout
    let isNew: Bool
    let save: (SavedLayout) -> Void
    let cancel: () -> Void

    /// More than these scroll, and half of the next one shows that there are more.
    private static let visibleTerminals = 6
    private static let rowHeight: CGFloat = 48

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "New Layout" : "Edit Layout").font(.headline)
            VStack(alignment: .leading, spacing: 5) {
                Text("Name")
                TextField("Name", text: $layout.name, prompt: Text(layout.folder.folderName)).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 8) {
                Explained("Commands", "Each one runs in its terminal when the layout opens. A terminal without one waits "
                    + "at its prompt.")
                if layout.terminals.count > Self.visibleTerminals {
                    // The fields draw their borders and the ring of the focus around themselves.
                    ScrollView { terminals.padding(.horizontal, 4) }
                        .padding(.horizontal, -4)
                        .frame(height: (CGFloat(Self.visibleTerminals) + 0.6) * Self.rowHeight)
                } else {
                    terminals
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(layout) }.keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 440)
    }

    private var terminals: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array($layout.terminals.enumerated()), id: \.element.id) { index, $terminal in
                let title = terminal.name ?? terminal.folder.folderName
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(index + 1). \(title)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    TextField("Command of terminal \(index + 1), \(title)", text: $terminal.command, prompt: Text("No command"))
                        .labelsHidden()
                        .font(.system(size: 12, design: .monospaced))
                }
            }
        }
    }
}
