import Foundation
import SkeinLink
import Testing
@testable import TerminalPrototype

@MainActor
struct RunningWorkTests {
    private let terminal: dev_t = 5

    /// IDs above those of real processes, so that the label is the name.
    private func entry(
        _ id: pid_t, _ name: String, parent: pid_t, group: pid_t, foreground: pid_t, terminal: dev_t = 5
    ) -> ProcessTable.Entry {
        ProcessTable.Entry(
            id: id, parent: parent, terminal: terminal, started: .now, name: name,
            group: group, foregroundGroup: foreground
        )
    }

    /// `login` and the shell, followed by what the shell runs.
    private func table(foreground: pid_t, _ entries: [ProcessTable.Entry] = []) -> ProcessTable {
        ProcessTable(entries: [
            entry(900_001, "login", parent: 900_000, group: 900_001, foreground: foreground),
            entry(900_002, "zsh", parent: 900_001, group: 900_002, foreground: foreground),
        ] + entries)
    }

    private func programs(
        _ table: ProcessTable, includingForeground: Bool = true, listening: Set<pid_t> = []
    ) -> [String] {
        table.runningPrograms(in: terminal, includingForeground: includingForeground) { listening.contains($0.id) }
    }

    @Test func aShellAtThePromptRunsNothing() {
        #expect(programs(table(foreground: 900_002), listening: [900_001, 900_002]).isEmpty)
    }

    @Test func theForegroundJobIsNamedByItsLeader() {
        let led = table(foreground: 900_011, [
            entry(900_010, "helper", parent: 900_011, group: 900_011, foreground: 900_011),
            entry(900_011, "make", parent: 900_002, group: 900_011, foreground: 900_011),
        ])
        #expect(programs(led) == ["make"])
        let leaderless = table(foreground: 900_009, [
            entry(900_010, "sort", parent: 900_002, group: 900_009, foreground: 900_009),
            entry(900_011, "less", parent: 900_002, group: 900_009, foreground: 900_009),
        ])
        #expect(programs(leaderless) == ["sort"])
    }

    @Test func aBackgroundProcessCountsOnlyWhenItListens() {
        let background = table(foreground: 900_002, [
            entry(900_010, "vite", parent: 900_002, group: 900_010, foreground: 900_002),
            entry(900_011, "sleep", parent: 900_002, group: 900_011, foreground: 900_002),
            // Its parent has ended.
            entry(900_012, "api", parent: 1, group: 900_012, foreground: 900_002),
        ])
        #expect(programs(background, listening: [900_010, 900_012]) == ["vite", "api"])
        #expect(programs(background).isEmpty)
    }

    @Test func withoutTheForegroundOnlyListenersOutsideItCount() {
        let claude = table(foreground: 900_010, [
            entry(900_010, "claude", parent: 900_002, group: 900_010, foreground: 900_010),
            entry(900_011, "mcp", parent: 900_010, group: 900_010, foreground: 900_010),
            // Started by Claude, so without a terminal.
            entry(900_012, "vite", parent: 900_010, group: 900_012, foreground: 0, terminal: -1),
        ])
        let listening: Set<pid_t> = [900_011, 900_012]
        #expect(programs(claude, includingForeground: false, listening: listening) == ["vite"])
    }

    @Test func aShellWithoutLoginIsNoProgram() {
        let bare = ProcessTable(entries: [
            entry(900_002, "zsh", parent: 900_000, group: 900_002, foreground: 900_010),
            entry(900_010, "vim", parent: 900_002, group: 900_010, foreground: 900_010),
        ])
        #expect(programs(bare) == ["vim"])
    }

    @Test func aNameAppearsOnce() {
        let servers = table(foreground: 900_010, [
            entry(900_010, "vite", parent: 900_002, group: 900_010, foreground: 900_010),
            entry(900_011, "vite", parent: 900_002, group: 900_011, foreground: 900_010),
            entry(900_012, "api", parent: 900_002, group: 900_012, foreground: 900_010),
            entry(900_013, "api", parent: 900_002, group: 900_013, foreground: 900_010),
        ])
        #expect(programs(servers, listening: [900_011, 900_012, 900_013]) == ["vite", "api"])
    }

    @Test(arguments: [
        ([], [], "", ""),
        (
            [], ["vite"],
            "vite is still running in it and will be stopped.",
            "vite is still running and will be stopped."
        ),
        (
            [], ["vite", "vim"],
            "vite and vim are still running in it and will be stopped.",
            "vite and vim are still running and will be stopped."
        ),
        (
            [], ["vite", "vim", "make"],
            "vite, vim and 1 more are still running in it and will be stopped.",
            "vite, vim and 1 more are still running and will be stopped."
        ),
        (
            [.claude], [],
            "Claude is still working in it and will be stopped.",
            "1 Claude session is still working. You can continue it after the next start."
        ),
        (
            [.claude, .claude, .claude], [],
            "3 Claude sessions are still working in it and will be stopped.",
            "3 Claude sessions are still working. You can continue them after the next start."
        ),
        (
            [.gemini, .claude], [],
            "2 agent sessions are still working in it and will be stopped.",
            "2 agent sessions are still working. You can continue them after the next start."
        ),
        (
            [.claude], ["vite"],
            "Claude is still working in it and will be stopped. vite is still running in it and will be stopped.",
            "1 Claude session is still working. You can continue it after the next start. "
                + "vite is still running and will be stopped."
        ),
    ] as [([Agent], [String], String, String)])
    func theTextsSayWhatStops(agents: [Agent],programs: [String], close: String, quit: String) {
        let work = RunningWork(busyAgents: agents, programs: programs)
        #expect(work.closeText == close)
        #expect(work.quitText == quit)
        #expect(work.isEmpty == (agents.isEmpty && programs.isEmpty))
    }
}
