import Foundation

extension Pane {
    /// One line about what goes on in the terminal, or nil when there is nothing to say.
    func statusText(at date: Date = .now) -> String? {
        guard let agent else { return isPaused ? "Paused" : note }
        if agent.phase == .working, let activity = note ?? agent.detail ?? tasks.label { return activity }
        return agent.label(at: date)
    }

    var isStuck: Bool { agent?.isStuck == true }
}
