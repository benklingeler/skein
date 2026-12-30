import AppKit

/// What the Command menu does, always in the terminal that has the keyboard.
extension MainWindowController {
    private var pane: Pane? { store.active.focusedPane }
    private var shell: PaneShell? { pane?.shell }

    @objc func writeCommand(_: Any?) { shell?.startQuestion() }
    @objc func fixLastCommand(_: Any?) { shell?.fixLast() }

    @objc func previousCommand(_: Any?) { pane?.session.perform(.previousPrompt) }
    @objc func nextCommand(_: Any?) { pane?.session.perform(.nextPrompt) }

    // MARK: - Output

    @objc func copyLastOutput(_: Any?) {
        guard let output = shell?.lastOutput, !output.isEmpty else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
    }

    /// Also of an earlier command. What it copies stays selected, so the user sees what it was.
    @objc func copyOutputHere(_: Any?) {
        guard let output = pane?.session.selectOutputAtMenu(), !output.isEmpty else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
    }

    /// Takes back what a program has left behind, such as strange characters or a hidden cursor. The new prompt is the
    /// one that the shell draws for an empty line.
    @objc func resetTerminal(_: Any?) {
        guard let pane else { return }
        pane.session.perform(.reset)
        if pane.shell.isAtPrompt { pane.session.send("\u{0C}") }
    }

    @objc func useSelectionForFind(_: Any?) {
        if let session = pane?.session, let selection = session.selection { session.search.use(selection) }
    }

    @objc func saveOutput(_: Any?) {
        guard let window, let pane else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = pane.displayTitle.replacing("/", with: "-") + ".txt"
        panel.message = "Saves everything that this terminal still shows when you scroll up."
        let text = pane.session.text
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    // MARK: - The menu in a terminal

    /// What is useful with the pointer in a terminal, without the shortcuts that the main menu shows.
    func terminalMenu() -> NSMenu {
        let menu = NSMenu()
        let link = pane?.session.linkAtMenu
        let groups: [[(String, Selector)]] = [
            linkActions(for: link),
            [("Copy", #selector(NSText.copy(_:))), ("Paste", #selector(NSText.paste)),
             ("Select All", #selector(NSResponder.selectAll))],
            [("Copy Output of This Command", #selector(copyOutputHere)),
             ("Copy Last Output", #selector(copyLastOutput)), ("Save Output…", #selector(saveOutput)),
             ("Find…", #selector(find)), ("Clear", #selector(clearTerminal))],
            [("Split Right", #selector(splitRight)), ("Split Down", #selector(splitDown)),
             ("Zoom Split", #selector(zoomSplit))],
            [("Show Folder in Finder", #selector(showFolder)), ("Copy Folder Path", #selector(copyFolderPath))],
            [("Close Terminal", #selector(closePane))],
        ]
        for group in groups where !group.isEmpty {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for (title, action) in group {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                if responds(to: action) { item.target = self }
                if [#selector(openLink), #selector(copyLink)].contains(action) { item.representedObject = link }
                menu.addItem(item)
            }
        }
        // Only to read, below the items about the output.
        if let record = shell?.last?.record, !record.command.isEmpty,
           let place = menu.items.firstIndex(where: { $0.action == #selector(copyLastOutput) }) {
            menu.insertItem(NSMenuItem(title: "Last Command: \(record.result)", action: nil, keyEquivalent: ""), at: place + 1)
        }
        return menu
    }

    /// Anything can look like a path, so only one with a file counts.
    private func linkActions(for link: String?) -> [(String, Selector)] {
        guard let link, let pane else { return [] }
        if TerminalSession.isWebLink(link) {
            return [("Open Link", #selector(openLink)), ("Copy Link", #selector(copyLink))]
        }
        guard FileReference(link, in: pane.directory) != nil else { return [] }
        return [("Open File", #selector(openLink)), ("Copy Path", #selector(copyLink))]
    }

    @objc func openLink(_ sender: Any?) {
        if let link = (sender as? NSMenuItem)?.representedObject as? String { pane?.session.open(link: link) }
    }

    @objc func copyLink(_ sender: Any?) {
        guard let link = (sender as? NSMenuItem)?.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
    }

    @objc func showFolder(_: Any?) {
        if let pane { NSWorkspace.shared.open(URL(filePath: pane.directory, directoryHint: .isDirectory)) }
    }

    @objc func copyFolderPath(_: Any?) {
        guard let pane else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pane.directory, forType: .string)
    }

    @objc func toggleSecureKeyboard(_: Any?) { store.services.settings.securesKeyboard.toggle() }

    // MARK: - Search

    @objc func searchCommands(_: Any?) {
        guard let window, let menu = NSApp.mainMenu else { return }
        quickSearch.show(.commands(of: menu, store: store, others: otherStores, perform: { item in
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

    @objc func pickFromOutput(_: Any?) {
        guard let window, let pane else { return }
        let picks = OutputPick.find(in: pane.session.text, folder: pane.directory)
        quickSearch.show(.picks(picks, actions: .init(insert: { [store] pick in
            pane.shell.changesWithoutKey()
            // A program gets the text as it is, a shell as one word.
            pane.session.paste(pane.shell.isAtPrompt ? pick.quoted : pick.insertion)
            store.focus(pane)
        }, copy: { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }, open: { [store] pick in
            if pick.kind == .folder {
                store.addTab(in: pick.path(in: pane.directory))
            } else {
                pane.session.open(link: pick.text)
            }
        })), over: window)
    }

    @objc func searchLayouts(_: Any?) {
        guard let window else { return }
        quickSearch.show(.layouts(in: store) { [weak self] in self?.saveAsLayout(nil) }, over: window)
    }

    @objc func saveAsLayout(_: Any?) {
        guard !store.active.tabs.isEmpty else { return }
        store.services.layouts.draft = SavedLayout(store.active)
        NSApp.sendAction(#selector(AppDelegate.showSettings), to: nil, from: nil)
    }

    @objc func searchOutput(_: Any?) {
        guard let window else { return }
        quickSearch.show(.output(of: [store] + otherStores), over: window)
    }

    private var otherStores: [WorkspaceStore] { windows?.others(than: store) ?? [] }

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
        if pane.shell.takesLines {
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
        case #selector(searchHistory), #selector(searchSnippets), #selector(pickFromOutput), #selector(previousCommand), #selector(nextCommand),
             #selector(saveOutput), #selector(showFolder), #selector(copyFolderPath), #selector(resetTerminal):
            return pane != nil
        case #selector(useSelectionForFind):
            return pane?.session.selection?.isEmpty == false
        case #selector(copyLastOutput):
            return shell?.last?.record.command.isEmpty == false
        case #selector(toggleSecureKeyboard):
            item.state = store.services.settings.securesKeyboard ? .on : .off
            return true
        case #selector(saveAsSnippet):
            return snippetCommand != nil
        case #selector(searchOutput):
            return !store.panes.isEmpty
        case #selector(saveAsLayout):
            return !store.active.tabs.isEmpty
        default:
            return nil
        }
    }
}
