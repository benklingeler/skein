import Foundation
import SkeinLink

extension Pane {
    /// One line about what goes on in the terminal, or nil when there is nothing to say.
    func statusText(at date: Date = .now) -> String? {
        guard let agent else { return isPaused ? "Paused" : note ?? session.display.progress?.label }
        if agent.phase == .working, let activity = note ?? agent.detail ?? tasks.label { return activity }
        return agent.label(at: date, namesTools: settings.shows(.toolNames))
    }

    var isStuck: Bool { agent?.isStuck == true }

    /// Whether the title is only the folder.
    var isNamedAfterFolder: Bool { name == nil && title.isEmpty }

    var displayTitle: String { name ?? automaticTitle }

    /// What the terminal is called without a name from the user.
    var automaticTitle: String {
        if title.isEmpty { return folderLabel }
        // The shell sets the whole command as title until the agent has one of its own.
        guard !settings.shows(.toolNames), let agent = Agent(rawValue: String(title.prefix { $0 != " " })) else {
            return title
        }
        return agent.name
    }

    var folderLabel: String {
        settings.shows(.folderPaths) ? directory.abbreviatingHome : directory.folderName
    }
}

extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }

    var folderName: String { abbreviatingHome == "~" ? "Home" : (self as NSString).lastPathComponent }
}
