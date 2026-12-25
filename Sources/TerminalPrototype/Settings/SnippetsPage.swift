import SwiftUI

struct SnippetsPage: View {
    @Bindable var store: SnippetStore
    @State private var removed: Snippet?

    var body: some View {
        Form {
            Section {
                ForEach(store.snippets) { row($0) }
                if store.snippets.isEmpty {
                    Text("Snippets are commands that you keep under a name. Command > Snippets puts one in the terminal.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Button("New Snippet…") { store.draft = Snippet(name: "", command: "") }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $store.draft) { snippet in
            SnippetEditor(snippet: snippet, isNew: !store.snippets.contains { $0.id == snippet.id }) {
                store.save($0)
                store.draft = nil
            } cancel: {
                store.draft = nil
            }
        }
        .confirmationDialog(
            "Delete the snippet “\(removed?.name ?? "")”?",
            isPresented: Binding(get: { removed != nil }, set: { if !$0 { removed = nil } }), presenting: removed
        ) { snippet in
            Button("Delete", role: .destructive) { store.remove(snippet.id) }
        }
    }

    private func row(_ snippet: Snippet) -> some View {
        LabeledContent {
            HStack(spacing: 2) {
                IconButton(label: "Edit \(snippet.name)", symbol: "pencil") { store.draft = snippet }
                IconButton(label: "Delete \(snippet.name)", symbol: "trash") { removed = snippet }
            }
        } label: {
            Text(snippet.name).lineLimit(1)
            Text(snippet.command).font(.system(size: 11, design: .monospaced)).lineLimit(1)
        }
    }
}

struct SnippetEditor: View {
    @State var snippet: Snippet
    let isNew: Bool
    let save: (Snippet) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "New Snippet" : "Edit Snippet").font(.headline)
            VStack(alignment: .leading, spacing: 5) {
                Text("Name")
                TextField("Name", text: $snippet.name, prompt: Text("Restart the server")).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 5) {
                Explained("Command", "A word in double braces, such as {{branch}}, is asked for each time. "
                    + "A line break starts another command.")
                TextField(
                    "Command", text: $snippet.command, prompt: Text("ssh {{host}} sudo systemctl restart {{service}}"),
                    axis: .vertical
                )
                .labelsHidden()
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(3 ... 8)
                // A sheet gives its content as little height as it accepts.
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(snippet) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(snippet.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 440)
    }
}
