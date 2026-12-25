import AppKit

extension WorkspaceStore {
    /// Closes a terminal, but asks first while something runs in it.
    func close(_ pane: Pane, askingIn window: NSWindow?) {
        let work = RunningWork(in: [pane])
        guard !work.isEmpty, let window else { return remove(pane.id) }
        let alert = NSAlert()
        alert.messageText = "Close this terminal?"
        alert.informativeText = work.closeText
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [self] response in
            if response == .alertFirstButtonReturn { remove(pane.id) }
        }
    }
}
