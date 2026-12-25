import Darwin
import Foundation

/// What the programs in one terminal use at one moment.
nonisolated struct Usage: Equatable, Sendable {
    struct Program: Equatable, Sendable, Identifiable {
        let id: pid_t
        let name: String
        let memory: UInt64
        let cpuSeconds: Double
        /// In percent of one core, like in Activity Monitor. Nil until there is an earlier value to compare with.
        var cpu: Double?
        let ports: Set<UInt16>
    }

    struct Port: Equatable, Sendable, Identifiable {
        let number: UInt16
        let program: String
        var id: UInt16 { number }
    }

    private(set) var programs: [Program]
    let started: Date?
    let time: Date

    init(programs: [Program], started: Date?, time: Date) {
        self.programs = programs
        self.started = started
        self.time = time
    }

    init(of entries: [ProcessTable.Entry], at time: Date = .now) {
        programs = entries.compactMap { entry in
            guard let used = entry.consumption else { return nil }
            return Program(
                id: entry.id, name: entry.label, memory: used.memory, cpuSeconds: used.cpuSeconds, cpu: nil,
                ports: entry.listeningPorts
            )
        }
        started = entries.map(\.started).min()
        self.time = time
    }

    var memory: UInt64 { programs.reduce(0) { $0 + $1.memory } }

    var cpu: Double? {
        let known = programs.compactMap(\.cpu)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    var ports: [Port] {
        var seen: Set<UInt16> = []
        return programs
            .flatMap { program in program.ports.map { Port(number: $0, program: program.name) } }
            .sorted { $0.number < $1.number }
            .filter { seen.insert($0.number).inserted }
    }

    func compared(to earlier: Usage) -> Usage {
        let seconds = time.timeIntervalSince(earlier.time)
        guard seconds > 0 else { return self }
        let before = Dictionary(earlier.programs.map { ($0.id, $0.cpuSeconds) }, uniquingKeysWith: { first, _ in first })
        var result = self
        for index in programs.indices {
            guard let start = before[programs[index].id] else { continue }
            result.programs[index].cpu = max(0, programs[index].cpuSeconds - start) / seconds * 100
        }
        return result
    }
}

/// Reads the usage of some terminals again and again, but only while something shows it.
@Observable
final class UsageMonitor {
    private(set) var usage: [UUID: Usage] = [:]
    private let panes: () -> [Pane]

    init(panes: @escaping () -> [Pane]) {
        self.panes = panes
    }

    func run() async {
        // The CPU share needs two readings, so the second one follows quickly.
        var pause = Duration.milliseconds(400)
        while !Task.isCancelled {
            let devices = Dictionary(uniqueKeysWithValues: panes().compactMap { pane in
                pane.session.device.map { (pane.id, $0) }
            })
            let next = await Self.read(devices)
            usage = next.reduce(into: [:]) { result, reading in
                result[reading.key] = usage[reading.key].map(reading.value.compared) ?? reading.value
            }
            try? await Task.sleep(for: pause)
            pause = .seconds(2)
        }
    }

    @concurrent
    private nonisolated static func read(_ devices: [UUID: String]) async -> [UUID: Usage] {
        let table = ProcessTable.current()
        return devices.compactMapValues { path in
            ProcessTable.terminal(at: path).map { Usage(of: table.processes(in: $0)) }
        }
    }
}
