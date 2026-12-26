import AppKit

/// What the search panel can look through.
extension QuickSearch {
    // MARK: - Commands

    /// Every command of the menus that works now, every other terminal and workspace, and the snippets.
    static func commands(
        of menu: NSMenu, store: WorkspaceStore, others: [WorkspaceStore] = [],
        perform: @escaping (NSMenuItem) -> Void, insert: @escaping (String) -> Void
    ) -> QuickSearch {
        let all = menuResults(of: menu, perform: perform) + placeResults(in: store)
            + others.flatMap { placeResults(in: $0, isOther: true) }
            + store.services.snippets.snippets.map { snippetResult($0, insert: insert) }
            + store.services.layouts.layouts.map { layoutResult($0, in: store) }
        return QuickSearch(
            prompt: "Search commands and terminals", hint: "Return runs a command or opens a terminal."
        ) { text in
            SearchRank.sort(all, by: text, name: \.title, note: \.note)
        }
    }

    private static func menuResults(of menu: NSMenu, perform: @escaping (NSMenuItem) -> Void) -> [SearchResult] {
        // The menu of the app, with About and Quit, is the least likely one.
        let submenus = menu.items.compactMap(\.submenu)
        return (submenus.dropFirst() + submenus.prefix(1)).flatMap { submenu in
            // Asks each command whether it works now.
            submenu.update()
            return submenu.items.filter { item in
                guard let action = item.action, item.isEnabled, !item.isHidden, !item.hasSubmenu else { return false }
                return !ownActions.contains(action)
            }.map { item in
                SearchResult(
                    id: "command \(submenu.title) \(item.title)", title: item.title, note: submenu.title,
                    symbol: "command", shortcut: Shortcut(of: item)?.symbols ?? ""
                ) { .finish { perform(item) } }
            }
        }
    }

    /// The panel itself, and the numbered places, which have better names below.
    private static let ownActions = [
        #selector(MainWindowController.searchCommands), #selector(MainWindowController.openPane),
        #selector(MainWindowController.openWorkspace),
    ]

    /// Not the terminal and the workspace that the user is in.
    private static func placeResults(in store: WorkspaceStore, isOther: Bool = false) -> [SearchResult] {
        let terminals = store.workspaces.flatMap { workspace in
            workspace.panes.filter { isOther || $0.id != store.active.focusedPaneID }.map { pane in
                SearchResult(
                    id: "terminal \(pane.id)", title: pane.displayTitle,
                    note: [workspace.name, pane.statusText()].compactMap(\.self).joined(separator: ", "),
                    symbol: "terminal"
                ) { .finish { store.show(pane) } }
            }
        }
        let workspaces = store.workspaces.filter { isOther || $0 !== store.active }.map { workspace in
            SearchResult(
                id: "workspace \(workspace.id)", title: workspace.name, note: workspace.folder.abbreviatingHome,
                symbol: "folder"
            ) {
                .finish {
                    store.open(workspace)
                    store.bringForward?()
                }
            }
        }
        return terminals + workspaces
    }

    // MARK: - History

    /// Every command once, the last one first.
    static func history(_ history: CommandHistory, insert: @escaping (String) -> Void) -> QuickSearch {
        // Read again after a command was removed.
        var entries: [(record: CommandRecord, text: String)]?
        func load() -> [(record: CommandRecord, text: String)] {
            var seen = Set<String>()
            let loaded = history.all.reversed().filter { seen.insert($0.command).inserted }
                .map { ($0, "\($0.command) \($0.directory?.abbreviatingHome ?? "")".lowercased()) }
            entries = loaded
            return loaded
        }
        return QuickSearch(
            prompt: "Search the history",
            hint: "Return puts the command in the terminal. ⌘⌫ forgets it.",
            empty: { $0.isEmpty ? "No command ran yet" : "Nothing found" },
            remove: {
                history.remove($0.title)
                entries = nil
            },
            find: { text in
                let words = text.lowercased().split(separator: " ").map(String.init)
                return (entries ?? load()).lazy
                    .filter { entry in words.allSatisfy { entry.text.contains($0) } }
                    .prefix(limit)
                    .map { historyResult($0.record, insert: insert) }
            }
        )
    }

    private static func historyResult(_ record: CommandRecord, insert: @escaping (String) -> Void) -> SearchResult {
        // The history file of the shell has no folders, and often no times.
        let time = record.date == .distantPast ? nil : record.date.formatted(
            .relative(presentation: .named).locale(Locale(identifier: "en_US"))
        )
        let note = [
            record.hasFailed ? "Failed" : nil, record.directory?.folderName, time, record.time.map { "took \($0)" },
        ].compactMap(\.self).joined(separator: ", ")
        return SearchResult(
            id: record.command, title: record.command, note: note,
            symbol: record.hasFailed ? "exclamationmark.triangle" : "clock", isCode: true
        ) { .finish { insert(record.command) } }
    }

    // MARK: - Snippets

    static func snippets(
        _ store: SnippetStore, insert: @escaping (String) -> Void, add: @escaping () -> Void
    ) -> QuickSearch {
        let new = SearchResult(id: "new", title: "New Snippet…", symbol: "plus") { .finish(add) }
        return QuickSearch(
            prompt: "Search snippets", hint: "Return puts the snippet in the terminal."
        ) { text in
            let found = SearchRank.sort(store.snippets, by: text, name: \.name, note: \.command)
            return found.map { snippetResult($0, insert: insert) } + [new]
        }
    }

    private static func snippetResult(_ snippet: Snippet, insert: @escaping (String) -> Void) -> SearchResult {
        SearchResult(
            id: "snippet \(snippet.id)", title: snippet.name, note: snippet.command, symbol: "curlybraces"
        ) {
            fill(snippet, with: [:], insert: insert)
        }
    }

    /// Asks for one value after the other. The list shows what the command looks like so far.
    private static func fill(
        _ snippet: Snippet, with values: [String: String], insert: @escaping (String) -> Void
    ) -> SearchResult.Step {
        guard let blank = snippet.blanks.first(where: { values[$0] == nil }) else {
            return .finish { insert(snippet.filled(with: values)) }
        }
        return .ask(QuickSearch(
            prompt: "Value for “\(blank)”", hint: "Return goes on. Escape cancels."
        ) { text in
            let values = text.isEmpty ? values : values.merging([blank: text]) { $1 }
            return [SearchResult(
                id: "preview", title: snippet.filled(with: values), symbol: "curlybraces", isCode: true
            ) {
                // Return on an empty field leaves the value out.
                fill(snippet, with: values.merging([blank: text]) { $1 }, insert: insert)
            }]
        })
    }

    // MARK: - Layouts

    static func layouts(in store: WorkspaceStore, add: @escaping () -> Void) -> QuickSearch {
        let new = SearchResult(id: "new", title: "Save Workspace as Layout…", symbol: "plus") { .finish(add) }
        return QuickSearch(
            prompt: "Search layouts", hint: "Return opens a workspace and starts its commands."
        ) { text in
            let found = SearchRank.sort(store.services.layouts.layouts, by: text, name: \.name, note: \.folder)
            return found.map { layoutResult($0, in: store) } + [new]
        }
    }

    private static func layoutResult(_ layout: SavedLayout, in store: WorkspaceStore) -> SearchResult {
        SearchResult(
            id: "layout \(layout.id)", title: layout.name, note: layout.summary, symbol: "rectangle.split.2x1"
        ) { .finish { store.open(layout) } }
    }

    // MARK: - Picks

    struct PickActions {
        let insert: (OutputPick) -> Void
        let copy: (String) -> Void
        let open: (OutputPick) -> Void
    }

    /// Files, web addresses and more in the output of one terminal, the newest first.
    static func picks(_ picks: [OutputPick], actions: PickActions) -> QuickSearch {
        QuickSearch(
            prompt: "Pick from the output",
            hint: "Return puts it in the terminal. ⇧↩ copies it. ⌥↩ opens files, folders and web addresses.",
            empty: { $0.isEmpty ? "No files, web addresses or commits in the output" : "Nothing found" }
        ) { text in
            SearchRank.sort(picks, by: text, name: \.text, note: \.name).map { pick in
                let canOpen = [.web, .file, .folder].contains(pick.kind)
                return SearchResult(
                    id: pick.text, title: pick.text, note: pick.name, symbol: pick.symbol, isCode: true,
                    copy: { actions.copy(pick.text) }, open: canOpen ? { actions.open(pick) } : nil
                ) { .finish { actions.insert(pick) } }
            }
        }
    }

    // MARK: - Output

    /// Lines in all terminals. Terminals from before a restart have none until they are opened.
    static func output(of stores: [WorkspaceStore]) -> QuickSearch {
        // Read with the first key, as a long scrollback takes a moment.
        lazy var terminals = stores.flatMap { store in
            store.panes.map { (store, $0, OutputSearch($0.session.text)) }
        }
        return QuickSearch(
            prompt: "Find in all terminals", hint: "Return shows the line in its terminal.",
            empty: { $0.isEmpty ? "Type what you are looking for" : "Nothing found" }
        ) { text in
            guard !text.isEmpty else { return [] }
            let limit = max(10, limit / max(terminals.count, 1))
            return terminals.flatMap { store, pane, output in
                output.matches(text, limit: limit).map { match in
                    SearchResult(
                        id: "\(pane.id) \(match.later)", title: String(match.line.prefix(300)),
                        note: pane.displayTitle, symbol: "text.magnifyingglass", isCode: true
                    ) {
                        .finish {
                            store.show(pane)
                            pane.session.search.show(text, match: match.later)
                        }
                    }
                }
            }
        }
    }
}
