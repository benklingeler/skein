import Foundation

/// A link to the app that stays in one place. What "sk install" adds to other programs goes through it,
/// so all of that follows a new build, and the app itself when it is moved and started again.
public enum AppLink {
    public static func file(in folder: URL = Connection.folder) -> URL { folder.appending(path: "app") }

    public static func command(in folder: URL = Connection.folder) -> URL {
        file(in: folder).appending(path: "Contents/MacOS/sk")
    }

    static func integrations(in folder: URL) -> URL {
        file(in: folder).appending(path: "Contents/Resources/agents")
    }

    public static func point(to app: URL, in folder: URL = Connection.folder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try replaceLink(at: file(in: folder), with: app)
    }

    /// Puts the new link in place in one step, so a hook that runs right now finds one or the other.
    static func replaceLink(at link: URL, with target: URL) throws {
        let path = link.path(percentEncoded: false), wanted = target.withoutTrailingSlash
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != wanted else { return }
        let new = "\(path).\(UUID().uuidString)"
        try FileManager.default.createSymbolicLink(atPath: new, withDestinationPath: wanted)
        guard rename(new, path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(atPath: new)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}

extension URL {
    var withoutTrailingSlash: String {
        let path = path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
