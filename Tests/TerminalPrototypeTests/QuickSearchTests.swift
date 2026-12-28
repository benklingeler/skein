import AppKit
import Foundation
import Testing
@testable import TerminalPrototype

struct QuickSearchTests {
    private func result(_ title: String, note: String = "") -> SearchResult {
        SearchResult(id: title, title: title, note: note, symbol: "command") { .finish {} }
    }

    @Test func theBestNameComesFirst() {
        let titles = ["New Tab", "Split Right", "Tabs at the Left", "Install", "Select All"]
        func found(_ text: String) -> [String] {
            SearchRank.sort(titles, by: text, name: \.self, note: { $0 == "Install" ? "Skein" : "Shell" })
        }
        #expect(found("") == titles)
        #expect(found("tab") == ["Tabs at the Left", "New Tab"])
        #expect(found("SR") == ["Split Right"])
        #expect(found("all") == ["Select All", "Install"])
        #expect(found("right split") == ["Split Right"])
        #expect(found("skein") == ["Install"])
        #expect(found("tab zzz").isEmpty)
    }

    @Test func theArrowsGoAroundAndTypingStartsOver() {
        let all = ["one", "two", "three"].map { result($0) }
        let search = QuickSearch(prompt: "", hint: "") { text in all.filter { $0.title.hasPrefix(text) } }
        search.move(by: -1)
        #expect(search.selectedResult?.title == "three")
        search.move(by: 1)
        #expect(search.selectedResult?.title == "one")
        search.move(by: 1)
        search.text = "t"
        #expect(search.selectedResult?.title == "two")
        search.text = "x"
        search.move(by: 1)
        #expect(search.selectedResult == nil)
    }

    @Test(arguments: [
        (0, 0.2, "Finished", nil), (0, 3.24, "Finished after 3.2 sec", "3.2 sec"), (0, 4, "Finished after 4 sec", "4 sec"),
        (2, 0.2, "Failed with exit code 2", "Exit 2"),
        (1, 200.7, "Failed with exit code 1 after 3 min, 21 sec", "Exit 1, 3 min, 21 sec"),
        (nil, nil, "Finished", nil),
    ] as [(Int?, Double?, String, String?)])
    func aResultIsToldInWords(code: Int?, seconds: Double?, result: String, short: String?) {
        let record = CommandRecord(command: "make", date: .now, exitCode: code, seconds: seconds)
        #expect(record.result == result)
        #expect(record.shortResult == short)
    }

    @Test func theHistoryTellsHowLongACommandTook() {
        let history = CommandHistory()
        history.add(CommandRecord(
            command: "make", directory: "/tmp/skein", date: Date(timeIntervalSinceNow: -120), exitCode: 2, seconds: 95
        ))
        let search = QuickSearch.history(history) { _ in }
        #expect(search.results[0].note == "Failed, skein, 2 minutes ago, took 1 min, 35 sec")
    }

    @Test func theHistoryShowsEachCommandOnceAndForgetsOnDemand() {
        let history = CommandHistory()
        for (index, command) in ["git status", "ls", "git push", "git status"].enumerated() {
            history.add(CommandRecord(
                command: command, directory: "/tmp/skein", date: Date(timeIntervalSinceNow: Double(index - 10) * 60),
                exitCode: command == "git push" ? 1 : 0
            ))
        }
        var inserted = ""
        let search = QuickSearch.history(history) { inserted = $0 }
        #expect(search.results.map(\.title) == ["git status", "git push", "ls"])
        #expect(search.results[0].note == "skein, 7 minutes ago")
        #expect(search.results[1].note == "Failed, skein, 8 minutes ago")
        search.text = "GIT pu"
        #expect(search.results.map(\.title) == ["git push"])
        guard case let .finish(action) = search.results[0].choose() else { Issue.record("asks"); return }
        action()
        #expect(inserted == "git push")
        search.removeSelected()
        #expect(search.results.isEmpty)
        #expect(!history.hasRun("git push"))
        search.text = ""
        #expect(search.results.map(\.title) == ["git status", "ls"])
    }

    // MARK: - Snippets

    @Test func onlyPlainWordsInBracesAreBlanks() {
        let snippet = Snippet(name: "", command: "ssh {{host}} {{ user name }} docker ps --format '{{.Names}}' {{host}} {{}}")
        #expect(snippet.blanks == ["host", "user name"])
        #expect(snippet.filled(with: ["host": "a$1b", "user name": "x"])
            == "ssh a$1b x docker ps --format '{{.Names}}' a$1b {{}}")
        #expect(snippet.filled(with: [:]) == snippet.command)
    }

    @Test func aSnippetAsksForItsBlanksInTurn() {
        let store = SnippetStore()
        store.save(Snippet(name: "Restart", command: "ssh {{host}} restart {{service}}"))
        var inserted = ""
        let search = QuickSearch.snippets(store, insert: { inserted = $0 }, add: {})
        #expect(search.results.map(\.title) == ["Restart", "New Snippet…"])
        guard case let .ask(host) = search.results[0].choose() else { Issue.record("no question"); return }
        #expect(host.prompt == "Value for “host”")
        host.text = "web1"
        #expect(host.results[0].title == "ssh web1 restart {{service}}")
        guard case let .ask(service) = host.results[0].choose() else { Issue.record("no question"); return }
        service.text = "nginx"
        guard case let .finish(insert) = service.results[0].choose() else { Issue.record("asks again"); return }
        insert()
        #expect(inserted == "ssh web1 restart nginx")
    }

    @Test func snippetsSurviveARestart() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-snippets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "snippets.json")
        let store = SnippetStore(file: file)
        store.save(Snippet(name: " ", command: " git status\n"))
        store.save(Snippet(name: "Logs", command: "tail -f log"))
        store.save(Snippet(name: "Empty", command: "  "))
        var logs = store.snippets[1]
        logs.command = "tail -F log"
        store.save(logs)
        #expect(store.snippets.map(\.name) == ["git status", "Logs"])
        let again = SnippetStore(file: file)
        #expect(again.snippets == store.snippets)
        #expect(again.snippets[1].command == "tail -F log")
        let access = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(access == 0o600)
        again.remove(again.snippets[0].id)
        #expect(SnippetStore(file: file).snippets.map(\.name) == ["Logs"])
    }

    @Test func aBrokenFileIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-snippets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "snippets.json")
        try Data("[{".utf8).write(to: file)
        let store = SnippetStore(file: file)
        store.save(Snippet(name: "a", command: "b"))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.count == 2)
        #expect(try files.contains { try Data(contentsOf: folder.appending(path: $0)) == Data("[{".utf8) })
    }

    // MARK: - Output

    @Test func matchesAreCountedFromTheEnd() {
        let output = OutputSearch("error one\nfine\n  Error two error\nlast ERROR")
        #expect(output.matches("error", limit: 9) == [
            .init(line: "last ERROR", later: 0), .init(line: "Error two error", later: 1),
            .init(line: "error one", later: 3),
        ])
        #expect(output.matches("error", limit: 1).count == 1)
        #expect(output.matches("missing", limit: 9).isEmpty)
        #expect(output.matches("", limit: 9).isEmpty)
        #expect(OutputSearch("").matches("a", limit: 9).isEmpty)
    }

    @Test func aLongOutputIsSearchedWhileTyping() {
        let line = "2026-12-25 12:00:00 server handled request /api/things/42 in 12 ms\n"
        let output = OutputSearch(String(repeating: line, count: 150_000))
        let time = workingTime { #expect(output.matches("request", limit: 200).count == 200) }
        #expect(time < .seconds(1), "\(time)")
    }

    @Test func aFoundLineIsSelectedInItsTerminal() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        // Typed before that, the line would be on the screen twice.
        try await harness.wait { harness.isEditingLine }
        harness.type("print -l needle1 other needle2 needle1x")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        let search = QuickSearch.output(of: [harness.store])
        #expect(search.results.isEmpty)
        search.text = "needle1"
        // The newest first: "needle1x", "needle1" and the line with the command, which has two.
        #expect(search.results.count == 3)
        let found = try #require(search.results.first { $0.title == "needle1" })
        guard case let .finish(show) = found.choose() else { Issue.record("asks"); return }
        show()
        let bar = harness.pane.session.search
        try await harness.wait { bar.selected != nil }
        #expect(bar.isOpen)
        #expect(bar.needle == "needle1")
        try await harness.wait { bar.selected == 1 }
        #expect(bar.total == 4)
    }
}

/// Among the tests of the menu, because macOS knows only one Window menu at a time.
extension MainMenuTests {
    private func makeController() -> (MainWindowController, NSMenu) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let file = FileManager.default.temporaryDirectory.appending(path: "terminal-search-\(UUID().uuidString).json")
        let store = WorkspaceStore(file: file.withTwoWorkspaces) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        let controller = MainWindowController(store: store)
        return (controller, MainMenu.make(appName: "Skein", controller: controller))
    }

    @Test func onlyCommandsThatWorkNowAreOffered() throws {
        let (controller, menu) = makeController()
        var performed: [String] = []
        func search() -> QuickSearch {
            .commands(of: menu, store: controller.store, perform: { performed.append($0.title) }, insert: { _ in })
        }
        var titles = search().results.map(\.title)
        #expect(titles.contains("New Tab"))
        #expect(!titles.contains("Close Terminal"), "There is no terminal yet")
        #expect(!titles.contains("Search Commands…"))
        #expect(titles.contains(controller.store.workspaces[1].name))

        controller.store.addTab()
        controller.store.addTab()
        let commands = search()
        titles = commands.results.map(\.title)
        #expect(titles.contains("Close Terminal"))
        #expect(commands.results.filter { $0.id.hasPrefix("terminal") }.count == 1, "The open one is no place to go")
        commands.text = "close term"
        let close = try #require(commands.selectedResult)
        #expect(close.shortcut == "⌘W")
        guard case let .finish(action) = close.choose() else { Issue.record("asks"); return }
        action()
        #expect(performed == ["Close Terminal"])
    }

    /// Types in the real panel, off screen.
    @Test func theBlanksOfASnippetAreFilledOneAfterTheOther() async throws {
        let (controller, _) = makeController()
        let window = try #require(controller.window)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let snippets = controller.store.services.snippets
        snippets.save(Snippet(name: "Restart", command: "ssh {{host}} restart {{service}}"))
        var inserted: [String] = []
        controller.quickSearch.show(.snippets(snippets, insert: { inserted.append($0) }, add: {}), over: window)

        func type(_ text: String) async throws {
            try await Task.sleep(for: .milliseconds(200))
            let panel = try #require(controller.quickSearch.panel)
            let editor = try #require(panel.firstResponder as? NSTextView)
            #expect(editor.string.isEmpty, "Each question starts empty")
            editor.insertText(text, replacementRange: editor.selectedRange())
            panel.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            )))
        }
        try await type("rest")
        try await type("web1")
        #expect(inserted.isEmpty)
        try await type("nginx")
        #expect(inserted == ["ssh web1 restart nginx"])
        #expect(controller.quickSearch.panel == nil)
    }

    @Test func theUpperEdgeStaysWhileTheListShrinks() async throws {
        let (controller, menu) = makeController()
        let window = try #require(controller.window)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let search = QuickSearch.commands(of: menu, store: controller.store, perform: { _ in }, insert: { _ in })
        controller.quickSearch.show(search, over: window)
        let panel = try #require(controller.quickSearch.panel)
        let before = panel.frame
        search.text = "new tab"
        try await Task.sleep(for: .milliseconds(100))
        #expect(panel.frame.maxY == before.maxY)
        #expect(panel.frame.height < before.height)
        controller.quickSearch.close()
        #expect(controller.quickSearch.panel == nil)
    }
}
