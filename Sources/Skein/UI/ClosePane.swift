import AppKit

extension WorkspaceStore {
    /// Closes a terminal, but asks first while something runs in it.
    func close(_ pane: Pane, askingIn window: NSWindow?) {
        ask("Close this terminal?", about: [pane], in: window) { [self] in remove(pane.id) }
    }

    /// Closes a workspace with its terminals, but asks first while something runs in them.
    func close(_ workspace: Workspace, askingIn window: NSWindow?) {
        ask("Close \(workspace.name)?", about: workspace.panes, in: window) { [self] in close(workspace) }
    }

    private func ask(_ question: String, about panes: [Pane], in window: NSWindow?, close: @escaping () -> Void) {
        let work = RunningWork(in: panes)
        guard !work.isEmpty, let window else { return close() }
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = work.closeText
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { close() }
        }
    }
}
