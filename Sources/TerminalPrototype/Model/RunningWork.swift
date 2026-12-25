import Foundation
import SkeinLink

/// What closing panes or quitting would stop.
struct RunningWork: Equatable {
    /// One for each busy session.
    let busyAgents: [Agent]
    let programs: [String]

    init(busyAgents: [Agent], programs: [String]) {
        self.busyAgents = busyAgents
        self.programs = programs
    }

    init(in panes: [Pane], table: ProcessTable = .current()) {
        busyAgents = panes.filter { $0.agent?.isBusy == true }.map(\.agentKind)
        var seen: Set<String> = []
        programs = panes.flatMap { pane -> [String] in
            guard let device = pane.session.device, let terminal = ProcessTable.terminal(at: device) else { return [] }
            // In a pane with an agent session the foreground job is the agent, which counts as busy agent.
            return table.runningPrograms(in: terminal, includingForeground: pane.agent == nil)
        }
        .filter { seen.insert($0).inserted }
    }

    var isEmpty: Bool { busyAgents.isEmpty && programs.isEmpty }

    var closeText: String {
        text(
            agents: busyAgents.first.map { "\($0.name) is still working in it and will be stopped." },
            place: " in it"
        )
    }

    var quitText: String {
        let name = Set(busyAgents).count == 1 ? busyAgents[0].name : "agent"
        let agents: String? = switch busyAgents.count {
        case 0: nil
        case 1: "1 \(name) session is still working. You can continue it after the next start."
        default: "\(busyAgents.count) \(name) sessions are still working. You can continue them after the next start."
        }
        return text(agents: agents, place: "")
    }

    private func text(agents: String?, place: String) -> String {
        let running: String? = programList.map {
            "\($0) \(programs.count == 1 ? "is" : "are") still running\(place) and will be stopped."
        }
        return [agents, running].compactMap(\.self).joined(separator: " ")
    }

    private var programList: String? {
        switch programs.count {
        case 0: nil
        case 1: programs[0]
        case 2: "\(programs[0]) and \(programs[1])"
        default: "\(programs[0]), \(programs[1]) and \(programs.count - 2) more"
        }
    }
}
