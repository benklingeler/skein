import Foundation

/// The scripts of a JavaScript project, which npm, pnpm, yarn and bun run by name.
struct PackageScripts {
    static let runners: Set = ["npm", "pnpm", "yarn", "bun"]
    /// The commands that all versions of yarn have. yarn itself cannot be asked: it may first have to be downloaded.
    static let yarnCommands: [ProgramCompletion.Word] = [
        .init(text: "add", note: "Add a package"),
        .init(text: "bin", note: "Show where the programs of the packages are"),
        .init(text: "cache", note: "Manage the cache"),
        .init(text: "config", note: "Manage the settings"),
        .init(text: "info", note: "Show information about a package"),
        .init(text: "init", note: "Create a package.json"),
        .init(text: "install", note: "Install the packages of the project"),
        .init(text: "link", note: "Use a package from another folder"),
        .init(text: "pack", note: "Make an archive of the package"),
        .init(text: "remove", note: "Remove a package"),
        .init(text: "run", note: "Run a script of the project"),
        .init(text: "unlink", note: "Undo a link"),
        .init(text: "why", note: "Show why a package is installed"),
        .init(text: "workspace", note: "Run a command in one workspace"),
        .init(text: "workspaces", note: "Work with all workspaces"),
    ]

    /// What each script runs, by its name.
    let commands: [String: String]

    /// From the folder itself or the nearest one above it that has a package.json.
    init(in folder: URL) {
        var folder = folder.standardizedFileURL
        while true {
            if let data = try? Data(contentsOf: folder.appending(path: "package.json")) {
                let package = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                commands = (package?["scripts"] as? [String: String] ?? [:]).mapValues { command in
                    let line = command.replacing(/[\p{Cc}\s]+/, with: " ")
                    return line.count > 120 ? line.prefix(119) + "…" : line
                }
                return
            }
            let parent = folder.deletingLastPathComponent().standardizedFileURL
            guard parent.path != folder.path, folder.path != "/" else { break }
            folder = parent
        }
        commands = [:]
    }

    var words: [ProgramCompletion.Word] {
        commands.sorted { $0.key < $1.key }.map { .init(text: $0.key, note: $0.value) }
    }

    /// Whether the next word can be the name of a script.
    static func fits(_ line: CommandWords) -> Bool {
        runners.contains(line.program) && ["", "run", "run-script"].contains(line.arguments.joined(separator: " "))
    }
}
