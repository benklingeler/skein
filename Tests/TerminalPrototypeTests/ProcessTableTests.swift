import Foundation
import Testing
@testable import TerminalPrototype

struct ProcessTableTests {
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
}
