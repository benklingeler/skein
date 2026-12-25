import Foundation
import Testing
@testable import TerminalPrototype

struct UsageTests {
    private func entry(_ id: pid_t, parent: pid_t, terminal: dev_t = -1) -> ProcessTable.Entry {
        ProcessTable.Entry(id: id, parent: parent, terminal: terminal, started: .now, name: "p\(id)")
    }

    @Test func aTerminalHoldsItsProcessesAndTheirDescendants() {
        let table = ProcessTable(entries: [
            entry(1, parent: 0), entry(10, parent: 1, terminal: 5), entry(11, parent: 10, terminal: 5),
            // Without a terminal, like the commands an agent starts.
            entry(12, parent: 11), entry(13, parent: 12),
            entry(20, parent: 1, terminal: 6), entry(21, parent: 20),
        ])
        #expect(table.processes(in: 5).map(\.id) == [10, 11, 12, 13])
        #expect(table.processes(in: 7).isEmpty)
    }

    @Test(arguments: [
        ("node", ["node", "/project/node_modules/.bin/vite", "--port", "3000"], "vite"),
        ("node", ["next-server (v16.4.6)"], "next-server"),
        ("zsh", ["-zsh"], "zsh"),
        ("bash", ["/bin/bash", "--init-file", "/Skein.app/skein.bash"], "bash"),
        ("bash", ["bash", "/project/build.bash"], "build.bash"),
        ("fish", ["/usr/bin/fish", "--login", "--init-command", "source '/Skein.app/skein.fish'"], "fish"),
        ("2.1.358", ["claude", "--settings", "/tmp/settings.json"], "claude"),
        ("python3.13", ["python3.13", "-m", "http.server"], "python3.13"),
        ("Google Chrome", ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"], "Google Chrome"),
        ("login", [], "login"),
    ])
    func programsHaveTheNamePeopleKnow(name: String, arguments: [String], label: String) {
        #expect(ProcessTable.Entry.label(name: name, arguments: arguments) == label)
    }

    @Test func theCPUShareComesFromTwoReadings() {
        func usage(_ seconds: [pid_t: Double], at time: Double) -> Usage {
            Usage(
                programs: seconds.keys.sorted().map {
                    .init(id: $0, name: "p", memory: 100, cpuSeconds: seconds[$0] ?? 0, cpu: nil, ports: [8080])
                },
                started: nil, time: Date(timeIntervalSince1970: time)
            )
        }
        let first = usage([1: 10, 2: 5], at: 0)
        #expect(first.cpu == nil)
        let second = usage([1: 11, 2: 5, 3: 9], at: 2).compared(to: first)
        #expect(second.programs.map(\.cpu) == [50, 0, nil])
        #expect(second.cpu == 50)
        #expect(second.memory == 300)
        #expect(second.ports.map(\.number) == [8080])
    }

    @Test(arguments: [
        (5173, "vite", true), (3000, "next-server", true), (49151, "node", true),
        // A number that macOS chose, the channel of an agent, a database and the debugger of Node.
        (49152, "node", false), (51168, "claude", false), (8123, "gemini", false),
        (5433, "postgres", false), (6379, "docker", false), (9229, "node", false),
    ] as [(UInt16, String, Bool)])
    func onlyPortsForPeopleCountAsPages(number: UInt16, program: String, isPage: Bool) {
        #expect(Usage.Port(number: number, program: program).isPage == isPage)
    }

    @Test func aLoadIsMeasuredAgainstTheWholeMac() {
        let gigabyte: UInt64 = 1 << 30
        #expect([100, 200, 500].map { Usage.Load(cpu: $0, cores: 10) } == [.low, .medium, .high])
        #expect(Usage.Load(cpu: 200, cores: 4) == .high)
        #expect([1, 2, 4].map { Usage.Load(memory: $0 * gigabyte, installed: 16 * gigabyte) } == [.low, .medium, .high])
        #expect(Usage.Load(memory: 4 * gigabyte, installed: 64 * gigabyte) == .low)
    }
}
