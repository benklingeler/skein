import Foundation
import SkeinLink

extension Pane {
    /// One line about what goes on in the terminal, or nil when there is nothing to say.
    func statusText(at date: Date = .now) -> String? {
        guard let status else { return isPaused ? "Paused" : note ?? session.display.progress?.label }
        if status.phase == .working, let activity = note ?? status.detail ?? tasks.label { return activity }
        return status.label(at: date, namesTools: settings.shows(.toolNames))
    }

    var isStuck: Bool { status?.isStuck == true }

    /// Whether the title is only the folder.
    var isNamedAfterFolder: Bool { name == nil && titleIsFolder }

    /// Shells give the folder as title at the prompt.
    private var titleIsFolder: Bool { title.isEmpty || title.isShortPath(of: directory.abbreviatingHome) }

    var displayTitle: String { name ?? automaticTitle }

    /// What the terminal is called without a name from the user.
    var automaticTitle: String {
        if titleIsFolder { return folderLabel }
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

    /// Whether this is a path as shells show it. Fish leaves only the first letters of the folders above, as in
    /// "~/C/skein".
    func isShortPath(of path: String) -> Bool {
        let (short, long) = (components(separatedBy: "/"), path.components(separatedBy: "/"))
        return short.count == long.count && short.first == long.first && short.last == long.last
            && zip(short, long).allSatisfy { $1.hasPrefix($0) }
    }

    var folderName: String { abbreviatingHome == "~" ? "Home" : (self as NSString).lastPathComponent }
}
