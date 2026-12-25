import Foundation

/// What closing panes or quitting would stop.
struct RunningWork: Equatable {
    let busyAgents: Int
    let programs: [String]

    init(busyAgents: Int, programs: [String]) {
        self.busyAgents = busyAgents
        self.programs = programs
    }

    init(in panes: [Pane], table: ProcessTable = .current()) {
        busyAgents = panes.count { $0.agent?.isBusy == true }
        var seen: Set<String> = []
        programs = panes.flatMap { pane -> [String] in
            guard let device = pane.session.device, let terminal = ProcessTable.terminal(at: device) else { return [] }
            // In a pane with a Claude session the foreground job is Claude, which counts as busy agent.
            return table.runningPrograms(in: terminal, includingForeground: pane.agent == nil)
        }
        .filter { seen.insert($0).inserted }
    }

    var isEmpty: Bool { busyAgents == 0 && programs.isEmpty }

    var closeText: String {
        text(
            agents: busyAgents == 0 ? nil : "Claude is still working in it and will be stopped.",
            place: " in it"
        )
    }

    var quitText: String {
        let agents: String? = switch busyAgents {
        case 0: nil
        case 1: "1 Claude session is still working. You can continue it after the next start."
        default: "\(busyAgents) Claude sessions are still working. You can continue them after the next start."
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
