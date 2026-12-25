import AppKit

/// What the Command menu does, always in the terminal that has the keyboard.
extension MainWindowController {
    private var pane: Pane? { store.active.focusedPane }
    private var shell: PaneShell? { pane?.shell }

    @objc func writeCommand(_: Any?) { shell?.startQuestion() }
    @objc func fixLastCommand(_: Any?) { shell?.fixLast() }

    // MARK: - Search

    @objc func searchCommands(_: Any?) {
        guard let window, let menu = NSApp.mainMenu else { return }
        quickSearch.show(.commands(of: menu, store: store, perform: { item in
            guard let action = item.action else { return }
            NSApp.sendAction(action, to: item.target, from: item)
        }, insert: insert), over: window)
    }

    @objc func searchHistory(_: Any?) {
        guard let window else { return }
        quickSearch.show(.history(store.services.history, insert: insert), over: window)
    }

    @objc func searchSnippets(_: Any?) {
        guard let window else { return }
        quickSearch.show(.snippets(store.services.snippets, insert: insert) { [weak self] in
            self?.editSnippet(Snippet(name: "", command: ""))
        }, over: window)
    }

    @objc func searchOutput(_: Any?) {
        guard let window else { return }
        quickSearch.show(.output(of: store), over: window)
    }

    /// Keeps the line at the prompt, or the last command if there is none.
    @objc func saveAsSnippet(_: Any?) {
        if let command = snippetCommand { editSnippet(Snippet(name: "", command: command)) }
    }

    private var snippetCommand: String? {
        guard let shell else { return nil }
        let line = shell.isAtPrompt ? shell.line.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return line.isEmpty ? shell.last?.record.command : line
    }

    private func editSnippet(_ snippet: Snippet) {
        store.services.snippets.draft = snippet
        NSApp.sendAction(#selector(AppDelegate.showSettings), to: nil, from: nil)
    }

    /// Puts a command on the line of the shell without running it. A program that runs gets it as pasted text.
    private func insert(_ command: String) {
        guard let pane else { return }
        if pane.shell.isAtPrompt {
            pane.shell.edit(.set(command))
        } else {
            pane.session.paste(command)
        }
    }

    /// Nil for items that are not in this menu.
    func canPerformCommand(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(writeCommand):
            return shell?.canAsk == true
        case #selector(fixLastCommand):
            return shell?.canFix == true
        case #selector(searchHistory), #selector(searchSnippets):
            return pane != nil
        case #selector(saveAsSnippet):
            return snippetCommand != nil
        case #selector(searchOutput):
            return !store.panes.isEmpty
        default:
            return nil
        }
    }
}
