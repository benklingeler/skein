/// How much the window tells about the terminals. A level is only a set of details to start from.
enum DetailLevel: String, CaseIterable {
    case simple, builder, engineer

    var details: Set<Detail> {
        switch self {
        case .simple: []
        case .builder: [.toolNames, .folderPaths, .gitBranch]
        case .engineer: [.toolNames, .folderPaths, .gitBranch, .exactUsage, .programs]
        }
    }
}

/// One thing that the window can show, or leave out or say in plain words.
enum Detail: String, CaseIterable {
    /// CPU and memory as numbers instead of words.
    case exactUsage
    case programs
    /// "Allow Bash?" instead of "Wants to run a command", and the command of an agent instead of its name.
    case toolNames
    case folderPaths
    case gitBranch
    /// Also the ports that show no page in a browser.
    case allPorts
}

extension AppSettings {
    func shows(_ detail: Detail) -> Bool {
        detailChanges[detail.rawValue] ?? detailLevel.details.contains(detail)
    }

    func set(_ detail: Detail, to isShown: Bool) {
        detailChanges[detail.rawValue] = isShown == detailLevel.details.contains(detail) ? nil : isShown
    }

    /// Shows exactly what the level contains.
    func choose(_ level: DetailLevel) {
        detailLevel = level
        detailChanges = [:]
        asksForLevel = false
    }

    /// Only someone new is asked for a level, and again at the next start if they quit without an answer.
    func appStarted(isNew: Bool) {
        if asksForLevel == nil { asksForLevel = isNew }
    }
}
