import AppKit
import Testing
@testable import TerminalPrototype

struct OutputPickTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-picks-\(UUID().uuidString)")

    /// With the files "src/app.ts" and "it's.txt".
    private func makeFolder() throws {
        try FileManager.default.createDirectory(
            at: folder.appending(path: "src"), withIntermediateDirectories: true
        )
        for name in ["src/app.ts", "it's.txt"] { try Data().write(to: folder.appending(path: name)) }
    }

    private func picks(_ text: String) -> [OutputPick] { OutputPick.find(in: text, folder: folder.path) }

    @Test func partsOfAnOutputAreFoundTheNewestFirst() throws {
        try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let found = picks("""
        commit 1177ce3 and/or defaced 2026123 deadbeef1
        see (https://example.com/a_(b)?x=1&y=2). Or "http://localhost:3000/",
        src/app.ts:12:5: error, src/missing.ts:3
        diff --git a/src/app.ts b/src/app.ts
        ID 6f1c1d9e-0b0a-4c3e-9d59-3f0a5b7c1a2b from 10.0.0.1:8080, not 300.1.1.1 or 1.2.3
        src/
        """)
        #expect(found.map(\.text) == [
            "src/", "10.0.0.1:8080", "6f1c1d9e-0b0a-4c3e-9d59-3f0a5b7c1a2b", "src/app.ts", "src/app.ts:12:5",
            "http://localhost:3000/", "https://example.com/a_(b)?x=1&y=2", "deadbeef1", "1177ce3",
        ])
        #expect(found.map(\.kind) == [.folder, .address, .id, .file, .file, .web, .web, .commit, .commit])
        #expect(found[4].insertion == "src/app.ts")
        #expect(found[4].path(in: folder.path) == folder.path + "/src/app.ts")
        #expect(picks("").isEmpty)
        // Some shells put one behind an address that is typed in front of a quote.
        #expect(picks(#"curl https://example.com/a\"#).map(\.text) == ["https://example.com/a"])
    }

    @Test func aShellGetsOneWord() {
        #expect(OutputPick("src/app.ts", .file).quoted == "src/app.ts")
        #expect(OutputPick("https://a.de/?x=1&y=$(ls)", .web).quoted == "'https://a.de/?x=1&y=$(ls)'")
        #expect(OutputPick("it's.txt", .file).quoted == "'it'\\''s.txt'")
        #expect(OutputPick("~/a(b)", .file).quoted == "~/'a(b)'")
    }

    @Test func aLongOutputIsReadAtOnce() {
        let line = "2026-12-26 12:00:00 server handled /api/things/42 for 10.0.0.1 in src/app.ts:12 (abc1234)\n"
        let text = String(repeating: line, count: 100_000)
        let time = workingTime { #expect(picks(text).count == 2) }
        #expect(time < .seconds(1), "\(time)")
        // Each word is another one and has to be looked up.
        let words = (0 ..< 2000).map { line in (0 ..< 10).map { "w\(line)/\($0)" }.joined(separator: " ") }
        let slowest = workingTime { #expect(picks(words.joined(separator: "\n")).isEmpty) }
        #expect(slowest < .seconds(1), "\(slowest)")
    }

    @Test func aPickIsInsertedCopiedOrOpened() {
        var done: [String] = []
        let search = QuickSearch.picks(
            [OutputPick("https://example.com", .web), OutputPick("1177ce3", .commit)],
            actions: .init(insert: { done.append("insert \($0.text)") }, copy: { done.append("copy \($0)") },
                           open: { done.append("open \($0.text)") })
        )
        #expect(search.results.map(\.note) == ["Web address", "Commit"])
        #expect(search.results[1].open == nil, "nothing opens a commit")
        if case let .finish(act) = search.results[1].choose() { act() }
        search.results[1].copy?()
        search.results[0].open?()
        #expect(done == ["insert 1177ce3", "copy 1177ce3", "open https://example.com"])
        search.text = "177"
        #expect(search.results.map(\.title) == ["1177ce3"])
        let empty = QuickSearch.picks([], actions: .init(insert: { _ in }, copy: { _ in }, open: { _ in }))
        #expect(empty.empty("") == "No files, web addresses or commits in the output")
    }

    /// The second one waits for the next key before it lets the hooks of zsh run. oh-my-zsh uses it.
    @Test(arguments: [
        "zle -A .bracketed-paste bracketed-paste",
        "autoload -Uz bracketed-paste-magic; zle -N bracketed-paste bracketed-paste-magic",
    ])
    func aPickGoesToTheLineOfTheShell(setup: String) async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        try await harness.wait { harness.isEditingLine }
        harness.type(setup)
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        try await harness.wait { harness.isEditingLine }
        harness.type("cat ")
        let shell = harness.pane.shell
        try await harness.wait { shell.line == "cat " }
        harness.pane.session.paste(OutputPick("a&b.txt", .file).quoted)
        try await harness.wait { shell.line == "cat 'a&b.txt'" }
        harness.type(" x")
        try await harness.wait { shell.line == "cat 'a&b.txt' x" }
    }
}
