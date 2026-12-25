import AppKit

extension WorkspaceStore {
    /// Closes a terminal, but asks first while something runs in it.
    func close(_ pane: Pane, askingIn window: NSWindow?) {
        guard let workspace = workspaces.first(where: { $0.pane(pane.id) != nil }) else { return }
        let work = RunningWork(in: [pane])
        guard !work.isEmpty, let window else { return workspace.remove(pane.id) }
        let alert = NSAlert()
        alert.messageText = "Close this terminal?"
        alert.informativeText = work.closeText
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { workspace.remove(pane.id) }
        }
    }
}
