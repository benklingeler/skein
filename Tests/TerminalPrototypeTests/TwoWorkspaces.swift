import Foundation
@testable import TerminalPrototype

extension URL {
    /// The same file, with two empty workspaces in it unless it is there already. The app itself starts with one.
    var withTwoWorkspaces: URL {
        guard !FileManager.default.fileExists(atPath: path) else { return self }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let saved = WorkspaceStore.Saved(workspaces: ["Workspace 1", "Workspace 2"].map { .init(name: $0, folder: home) })
        try? FileManager.default.createDirectory(at: deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: self)
        return self
    }
}
