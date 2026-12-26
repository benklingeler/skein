import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// Draws the window with every sidebar state in light and dark, to look at:
/// WINDOW_PICTURES=<folder> scripts/test.sh --filter WindowPictureTests
/// The split is drawn at several window sizes, the sidebar also alone, as a list and as a rail.
@Suite(.serialized)
struct WindowPictureTests: PictureSuite {
    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func everyStateIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let state = FileManager.default.temporaryDirectory.appending(path: "terminal-window-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: state) }
        let store = WorkspaceStore(file: state.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        let controller = MainWindowController(store: store)
        let window = try #require(controller.window)
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        // The window remembers the size that the last run left.
        window.setContentSize(NSSize(width: 1180, height: 760))

        store.workspaces[1].name = "A workspace with a name that is far too long for the sidebar"
        store.workspaces[1].folder = "/Users/Shared/projects/a-long-folder-name/packages/website"
        try await save(window, "empty-\(theme)")

        store.open(store.workspaces[1])
        for _ in 0 ..< 4 { store.addTab() }
        store.open(store.workspaces[0])
        store.addTab()
        store.split(.sideBySide)
        store.addTab()
        try await Task.sleep(for: .seconds(2))

        let first = store.workspaces[0].panes
        let second = store.workspaces[1].panes
        show(.init(.userPromptSubmit), "Fix the login page", in: first[0], since: 60 * 7)
        for (id, subject) in [("1", "Find the cause"), ("2", "Fix the redirect after signing in"), ("3", "Write tests")] {
            first[0].received(.task(id, subject), isWatched: false)
        }
        for (id, status) in [("1", "completed"), ("2", "in_progress")] {
            var update = HookEvent(.postToolUse, tool: "TaskUpdate")
            update.toolInput = .init(taskID: id, status: status)
            first[0].received(update, isWatched: false)
        }
        var request = HookEvent(.permissionRequest, tool: "Bash")
        request.toolInput = .init(command: "pnpm update --recursive --latest && pnpm install --frozen-lockfile=false")
        show(request, "Update the packages", in: first[1])
        show(.init(.preToolUse, tool: "AskUserQuestion"), "Plan the release", in: first[2], since: 60 * 130)
        show(.init(.userPromptSubmit), "Move the customers", in: second[0])
        second[0].noteChanged(to: "Migrating customers, 3 of 12")
        var stop = HookEvent(.stop)
        stop.lastAnswer = "The import now reads files **line by line**, so a 4 GB file needs 60 MB of memory. "
            + "I added tests for empty files, files without a last line break and files that are not UTF-8."
        show(stop, "Write tests for the import of very large files", in: second[1], since: 60 * 3)
        show(.init(.stopFailure, error: "rate_limit"), "Clean up the styles", in: second[2])
        show(.init(.permissionRequest, tool: "mcp__calendar__list_events"), "Check dates", in: second[3])
        try await save(window, "states-\(theme)")

        store.focus(first[1])
        for (width, height) in [(1180, 760), (760, 560), (480, 640), (380, 280)] {
            window.setContentSize(NSSize(width: width, height: height))
            try await save(window, "split-\(width)-\(theme)")
        }
        try await saveSidebar(of: store, in: window.appearance, "sidebar-\(theme)")
        try await saveSidebar(of: store, width: 60, in: window.appearance, "rail-\(theme)")

        // One port for a page and one that macOS chooses, which only shows with all ports.
        let port = theme == "dark" ? 18081 : 18080
        first[1].session.paste("python3 -c 'import socket,time; s=[socket.create_server((\"127.0.0.1\",p)) for p in (\(port),0)]; time.sleep(60)'")
        first[1].session.view.keyDown(with: try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        )))
        try await Task.sleep(for: .seconds(1))
        try await saveCard(TerminalCard(pane: first[1]), in: window.appearance, "card-terminal-\(theme)")
        try await saveCard(TerminalCard(pane: first[0]), in: window.appearance, "card-idle-\(theme)")
        try await saveCard(TerminalCard(pane: second[1]), in: window.appearance, "card-finished-\(theme)")
        let settings = store.services.settings
        func workspaceCard(_ index: Int) -> WorkspaceCard {
            WorkspaceCard(workspace: store.workspaces[index], settings: settings)
        }
        try await saveCard(workspaceCard(0), in: window.appearance, "card-workspace-\(theme)")
        try await saveCard(workspaceCard(1), in: window.appearance, "card-long-\(theme)")

        for level in DetailLevel.allCases {
            settings.choose(level)
            if level == .engineer { settings.set(.allPorts, to: true) }
            try await saveSidebar(of: store, in: window.appearance, "level-\(level)-sidebar-\(theme)")
            try await saveCard(TerminalCard(pane: first[1]), in: window.appearance, "level-\(level)-terminal-\(theme)")
            try await saveCard(workspaceCard(0), in: window.appearance, "level-\(level)-workspace-\(theme)")
        }
        settings.choose(.engineer)

        store.saveForQuit()
        let restarted = WorkspaceStore(file: state.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        try await saveSidebar(of: restarted, in: window.appearance, "sidebar-restarted-\(theme)")
        try await saveCard(TerminalCard(pane: restarted.panes[0]), in: window.appearance, "card-paused-\(theme)")
    }

    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func whatLiesOverATerminalIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let state = FileManager.default.temporaryDirectory.appending(path: "terminal-window-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: state) }
        let store = WorkspaceStore(file: state.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        let controller = MainWindowController(store: store)
        let window = try #require(controller.window)
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        store.open(store.workspaces[0])
        window.setContentSize(NSSize(width: 1500, height: 500))
        for _ in 0 ..< 3 { store.split(.sideBySide) }
        store.active.evenOutSplits()
        try await Task.sleep(for: .seconds(1))

        let displays = store.active.panes.map(\.session.display)
        displays[0].progressed(to: .init(state: .running, fraction: 0.6))
        displays[1].progressed(to: .init(state: .running, fraction: nil))
        displays[2].progressed(to: .init(state: .paused, fraction: 0.3))
        displays[3].progressed(to: .init(state: .failed, fraction: 0.8))
        for (index, display) in displays.enumerated() {
            display.scrolled(to: .init(total: 200, offset: 20 + index * 40, visible: 50))
        }
        try await Task.sleep(for: .milliseconds(100))
        for (index, display) in displays.enumerated() {
            display.scrolled(to: .init(total: 200, offset: 10 + index * 40, visible: 50))
        }
        displays[0].hovered(over: "https://example.com/docs")
        displays[1].hovered(over: "https://example.com/a/very/long/path/that/does/not/fit/into/one/terminal/index.html")
        store.active.toggleTypingInAll()
        try await save(window, "overlays-\(theme)")

        store.active.toggleZoom()
        displays[3].hovered(over: "https://example.com/docs")
        try await save(window, "zoomed-\(theme)")
        store.active.toggleZoom()

        for (pane, (command, end)) in zip(store.active.panes, [
            ("make all", (2, 12)),
            ("pnpm install --frozen-lockfile && pnpm run build --filter website -- --with-a-long-option", (1, 200)),
            ("ls", nil),
        ] as [(String, (Int, Double)?)]) {
            pane.shell.received(.started(command: command, prompt: "~ > "))
            if let (code, seconds) = end {
                pane.shell.received(.finished(
                    CommandRecord(command: command, date: .now, exitCode: code, seconds: seconds)
                ))
            }
            pane.session.send("clear; printf '%s\\n' '~ > \(command)'; seq 1 200\r")
            pane.session.display.hovered(over: nil)
        }
        store.active.panes[2].session.search.open()
        try await Task.sleep(for: .seconds(1))
        for pane in store.active.panes { pane.session.scroll(toRow: 60) }
        try await Task.sleep(for: .seconds(1))
        try await save(window, "pinned-\(theme)")
    }

    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func tabsOnTheirWayAreDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let state = FileManager.default.temporaryDirectory.appending(path: "terminal-window-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: state) }
        let store = WorkspaceStore(file: state.appending(path: "workspaces.json")) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        let appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        store.open(store.workspaces[1])
        store.open(store.workspaces[0])
        store.addTab()
        store.split(.sideBySide)
        store.addTab()
        let panes = store.panes
        panes[0].rename(to: "Server")
        panes[1].isRenaming = true
        try await saveSidebar(of: store, in: appearance, "tab-name-\(theme)")
        panes[1].isRenaming = false

        let drag = SidebarDrag()
        for (name, item, width, y) in [
            ("tab-drag", SidebarDrag.Item.tab(panes[0].id), 232.0, 150.0), ("tab-drag-first", .tab(panes[3].id), 232, 20),
            ("workspace-drag", .workspace(store.workspaces[0].id), 232, 900), ("rail-drag", .tab(panes[0].id), 60, 150),
        ] {
            try await saveSidebar(of: store, width: width, in: appearance, drag: drag, "\(name)-\(theme)") {
                drag.move(item, to: CGPoint(x: 30, y: y), in: store.dragSections)
            }
        }
    }

    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func theDetailPageIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let settings = AppSettings()
        for (name, level) in [("simple", DetailLevel.simple), ("changed", .engineer)] {
            settings.choose(level)
            if name == "changed" { settings.set(.allPorts, to: true) }
            try await saveCard(
                DetailPage(settings: settings).frame(width: 520, height: 460),
                in: NSAppearance(named: theme == "dark" ? .darkAqua : .aqua), "settings-detail-\(name)-\(theme)"
            )
        }
    }

    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func theSettingsWindowIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let state = FileManager.default.temporaryDirectory.appending(path: "terminal-settings-\(UUID().uuidString).json")
        let settings = AppSettings()
        let store = WorkspaceStore(file: state, services: ShellServices(settings: settings)) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        let main = MainWindowController(store: store)
        let menu = MainMenu.make(appName: "Skein", controller: main)
        let shortcuts = MenuShortcuts(menu: menu, settings: settings)
        let split = try #require(shortcuts.commands.first)
        shortcuts.change(split, to: Shortcut(key: "j", modifiers: [.command, .control]))
        settings.lightTheme = "iTerm2 Solarized Light"
        settings.darkTheme = "Dracula"
        settings.hotkey = "49 control+option+ "
        let controller = SettingsWindowController(services: store.services, shortcuts: shortcuts)
        let window = try #require(controller.window)
        let tabs = try #require(window.contentViewController as? NSTabViewController)
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        for (index, item) in tabs.tabViewItems.enumerated() {
            tabs.selectedTabViewItemIndex = index
            try await Task.sleep(for: .milliseconds(600))
            try await save(window, "settings-\(item.label.lowercased())-\(theme)")
        }
        try await saveCard(
            ThemeList(themes: TerminalColors.all.filter { $0.isDark == (theme == "dark") }, selection: .constant("Dracula")),
            in: window.appearance, "settings-themes-\(theme)"
        )
    }

    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func theMenuAndTheHintAreDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        func completion(_ label: String, _ note: String, _ kind: Completion.Kind) -> Completion {
            Completion(text: label, label: label, note: note, kind: kind, end: " ", before: 0, after: 0)
        }
        let long = "a-file-with-a-name-that-is-much-longer-than-the-menu-can-ever-show.txt"
        let few = [
            completion("checkout", "Switch branches or restore files", .command),
            completion("--amend", "Replace the last commit", .option),
            completion("Sources/", "", .folder), completion(long, "", .file), completion("main", "Branch", .value),
        ]
        let many = (1...20).map { completion("branch-\($0)", "Branch", .value) }
        for (name, completions, selected) in [("few", few, 0), ("one", [few[0]], nil), ("many", many, 1)] as [(String, [Completion], Int?)] {
            let list = CompletionList(
                completions: completions, selected: selected, width: CompletionList.width(for: completions), accept: { _ in }
            )
            try await saveCard(
                list.frame(width: list.size.width, height: list.size.height), in: appearance, "menu-\(name)-\(theme)"
            )
        }
        let states: [(String, CommandQuestion.State)] = [
            ("offered", .offered("Claude")), ("waiting", .waiting("Claude")), ("answered", .answered("")),
            ("explained", .answered("Finds the ten largest files in this folder and below, and sorts them by size, with the largest first.")),
            ("failed", .failed("Claude is not signed in. Run claude once in a terminal.")),
            ("offered-long", .offered("Antigravity")),
            ("missing", .failed("Install claude, codex, gemini, agy or ollama to let one of them write commands.")),
        ]
        for (name, state) in states {
            try await saveCard(QuestionHint(state: state), in: appearance, "hint-\(name)-\(theme)")
        }
    }

    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func theSearchPanelIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let state = FileManager.default.temporaryDirectory.appending(path: "terminal-search-\(UUID().uuidString).json")
        let store = WorkspaceStore(file: state) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        store.addTab()
        store.addTab(in: "/tmp")
        store.services.snippets.save(Snippet(name: "Restart a service", command: "ssh {{host}} restart {{service}}"))
        let commands: [(String, Int, Double)] = [
            ("git status", 0, 1), ("swift build", 1, 14), ("curl -s https://example.com/a/rather/long/path/that/does/not/fit/in/one/line?of=the&panel=here | jq .", 0, 300),
        ]
        for (command, exitCode, minutes) in commands.reversed() {
            store.services.history.add(CommandRecord(
                command: command, directory: "/Users/me/Code/skein", date: .now.addingTimeInterval(-60 * minutes),
                exitCode: exitCode, seconds: command.hasPrefix("swift") ? 95 : 0.1
            ))
        }
        let main = MainWindowController(store: store)
        let menu = MainMenu.make(appName: "Skein", controller: main)
        let window = try #require(main.window)
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.setContentSize(NSSize(width: 900, height: 600))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        let snippets = QuickSearch.snippets(store.services.snippets, insert: { _ in }, add: {})
        guard case let .ask(blank) = snippets.results[0].choose() else { Issue.record("no question"); return }
        let picks = OutputPick.find(in: """
        commit 1177ce3 10.0.0.1:8080 6f1c1d9e-0b0a-4c3e-9d59-3f0a5b7c1a2b /etc/hosts:12 /usr/bin
        https://example.com/a/rather/long/path/that/does/not/fit/in/one/line/of/the/panel/because/it/goes/on?of=the&panel=here
        """, folder: "/")
        let actions = QuickSearch.PickActions(insert: { _ in }, copy: { _ in }, open: { _ in })
        let searches: [(String, QuickSearch, String)] = [
            ("picks", .picks(picks, actions: actions), ""), ("picks-empty", .picks([], actions: actions), ""),
            ("layouts-empty", .layouts(in: store) {}, ""),
            ("commands", .commands(of: menu, store: store, perform: { _ in }, insert: { _ in }), ""),
            ("commands-typed", .commands(of: menu, store: store, perform: { _ in }, insert: { _ in }), "spl"),
            ("history", .history(store.services.history, insert: { _ in }), ""),
            ("snippets", snippets, ""),
            ("blank", blank, "web1"),
            ("output-empty", .output(of: [store]), ""),
            ("nothing", .history(store.services.history, insert: { _ in }), "zzz"),
        ]
        for (name, search, text) in searches {
            main.quickSearch.show(search, over: window)
            try await Task.sleep(for: .milliseconds(300))
            search.text = text
            try await save(window, "search-\(name)-\(theme)")
        }
        main.quickSearch.close()
        store.services.snippets.save(Snippet(name: "Logs", command: "tail -f /var/log/system.log"))
        for snippet in [nil, store.services.snippets.snippets[0]] {
            let editor = SnippetEditor(
                snippet: snippet ?? Snippet(name: "", command: ""), isNew: snippet == nil, save: { _ in }, cancel: {}
            )
            try await saveCard(editor, in: window.appearance, "snippet-\(snippet == nil ? "new" : "edit")-\(theme)")
        }
        try await saveCard(
            SnippetsPage(store: store.services.snippets).frame(width: 520, height: 260), in: window.appearance,
            "settings-snippets-\(theme)"
        )

        var layout = SavedLayout(store.active)
        layout.name = "Shop"
        layout.folder = "/Users/me/Code/shop"
        layout.terminals = [
            .init(id: UUID(), folder: "/Users/me/Code/shop", command: "pnpm run dev"),
            .init(id: UUID(), folder: "/Users/me/Code/shop/a-folder-with-a-name-that-is-longer-than-the-window-is-wide-by-far"),
        ]
        var large = layout
        large.id = UUID()
        large.name = "A layout with a name that is much longer than the page of the settings is wide, by far"
        large.terminals += (1 ... 7).map { .init(id: UUID(), folder: "/tmp", name: "Log \($0)", command: "tail -f \($0).log") }
        for (name, layout) in [("new", layout), ("many", large)] {
            store.services.layouts.save(layout)
            let editor = LayoutEditor(layout: layout, isNew: name == "new", save: { _ in }, cancel: {})
            try await saveCard(editor, in: window.appearance, "layout-\(name)-\(theme)")
        }
        try await saveCard(
            LayoutsPage(store: store.services.layouts).frame(width: 520, height: 260), in: window.appearance,
            "settings-layouts-some-\(theme)"
        )
        main.quickSearch.show(.layouts(in: store) {}, over: window)
        try await Task.sleep(for: .milliseconds(300))
        try await save(window, "search-layouts-\(theme)")
        main.quickSearch.close()
    }

    @Test(.enabled(if: folder != nil), arguments: ["light", "dark"])
    func theLevelQuestionIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        try showBehindDesktop(window)
        defer { window.close() }
        let settings = AppSettings()
        settings.appStarted(isNew: true)
        LevelQuestion.ask(settings, in: window)
        try await save(window, "level-question-\(theme)")
    }

    private func saveSidebar(
        of store: WorkspaceStore, width: CGFloat = 232, in appearance: NSAppearance?, drag: SidebarDrag = SidebarDrag(),
        _ name: String, prepare: () -> Void = {}
    ) async throws {
        let sidebar = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: width, height: 560),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        sidebar.isReleasedWhenClosed = false
        sidebar.appearance = appearance
        sidebar.contentView = NSHostingView(rootView: SidebarView(store: store, drag: drag).background(Color.brandFrame))
        sidebar.orderBack(nil)
        try await Task.sleep(for: .milliseconds(300))
        prepare()
        try await save(sidebar, name)
        sidebar.close()
    }

    private func show(_ event: HookEvent, _ title: String, in pane: Pane, since seconds: Double = 0) {
        pane.received(event, isWatched: false, now: .now.addingTimeInterval(-seconds))
        pane.titleChanged(to: title)
    }
}

private extension HookEvent {
    init(_ name: Name, tool: String? = nil, error: String? = nil) {
        self.init(name: name.rawValue, sessionID: "s", toolName: tool, error: error)
    }

    static func task(_ id: String, _ subject: String) -> HookEvent {
        var event = HookEvent(.taskCreated)
        event.taskID = id
        event.taskSubject = subject
        return event
    }
}
