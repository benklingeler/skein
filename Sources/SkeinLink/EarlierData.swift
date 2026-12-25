import Foundation

/// Until version 0.1 of December 2026 the app had another bundle ID, and so another folder and other settings.
public enum EarlierData {
    public static let bundleIdentifier = "dev.local.terminal-prototype"

    static func folder(beside folder: URL) -> URL {
        folder.deletingLastPathComponent().appending(path: bundleIdentifier)
    }

    /// Whether there are workspaces from then and none from now.
    public static func exists(beside folder: URL = Connection.folder) -> Bool {
        FileManager.default.fileExists(atPath: workspaces(in: self.folder(beside: folder)))
            && !FileManager.default.fileExists(atPath: workspaces(in: folder))
    }

    /// Moves everything into the new folder. A link takes the old place, because the settings of other programs,
    /// such as the plugin of Claude Code, still name it.
    public static func move(to folder: URL = Connection.folder) throws {
        let files = FileManager.default, old = self.folder(beside: folder)
        guard exists(beside: folder) else { return }
        // "sk install" may have made the new folder already, with nothing in it but the link to the app.
        if files.fileExists(atPath: folder.path) {
            for file in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                let earlier = old.appending(path: file.lastPathComponent)
                if (try? files.attributesOfItem(atPath: earlier.path)) != nil { try files.removeItem(at: earlier) }
                try files.moveItem(at: file, to: earlier)
            }
            try files.removeItem(at: folder)
        }
        try files.moveItem(at: old, to: folder)
        try files.createSymbolicLink(at: old, withDestinationURL: folder)
    }

    /// The size of the window and the like, unless there are new ones.
    public static func copySettings(to defaults: UserDefaults = .standard, from domain: String = bundleIdentifier) {
        for (key, value) in defaults.persistentDomain(forName: domain) ?? [:] where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    private static func workspaces(in folder: URL) -> String { folder.appending(path: "workspaces.json").path }
}
