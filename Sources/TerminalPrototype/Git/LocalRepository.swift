import Foundation

/// A repository that lies in one of the folders with projects.
nonisolated struct LocalRepository: Identifiable, Hashable, Sendable {
    let folder: GitFolder
    var remote: RemoteAddress?
    /// Who its commits are from, where the repository says so itself.
    var identity: GitIdentity?

    var id: String { folder.root }
    var name: String { folder.root.folderName }

    init(folder: GitFolder, remote: RemoteAddress? = nil, identity: GitIdentity? = nil) {
        self.folder = folder
        self.remote = remote
        self.identity = identity
    }

    /// Reads the settings of the repository without git, because there can be hundreds.
    init(folder: GitFolder) {
        self.folder = folder
        let config = (try? String(contentsOfFile: folder.common + "/config", encoding: .utf8)).map(GitConfig.init(file:))
        let remotes = config?.remotes ?? []
        remote = (remotes.first { $0.name == "origin" } ?? remotes.first)?.address
        identity = config.map(\.identity).flatMap { $0.email.isEmpty ? nil : $0 }
    }

    // MARK: - Search

    /// What programs download or build. No project of the user lies in there.
    private static let skipped: Set<String> = [
        "node_modules", "vendor", "pods", "build", "dist", "target", "deriveddata", "venv", "__pycache__", "library",
    ]
    private static let mostFolders = 30000
    private static let deepest = 7

    /// Every repository in some folders, but not the ones inside another one.
    @concurrent
    static func find(in roots: [String]) async -> [LocalRepository] {
        var found: [String: LocalRepository] = [:]
        var visited = 0
        for root in roots {
            var level = [URL(filePath: root.onDisk, directoryHint: .isDirectory)]
            for depth in 0 ... deepest {
                var next: [URL] = []
                for folder in level where visited < mostFolders {
                    guard !Task.isCancelled else { return [] }
                    visited += 1
                    if let repository = GitFolder(root: folder.path) {
                        found[repository.root] = LocalRepository(folder: repository)
                        // Someone can keep notes about all projects in a repository around them.
                        if depth > 0 { continue }
                    }
                    next += folders(in: folder)
                }
                level = next
            }
        }
        return found.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private static func folders(in folder: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let entries = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        )
        return (entries ?? []).filter { entry in
            guard let values = try? entry.resourceValues(forKeys: keys) else { return false }
            return values.isDirectory == true && values.isSymbolicLink != true && values.isPackage != true
                && !skipped.contains(entry.lastPathComponent.lowercased())
        }
    }

    /// The usual names for a folder with projects, or for a link to one on another disk. macOS asks the user before an
    /// app looks into Documents or the Desktop, so those are only searched if the user adds them.
    static func usualFolders(in home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        let names: Set<String> = [
            "code", "developer", "dev", "projects", "projekte", "repos", "repositories", "git", "github", "gitlab", "src",
            "source", "work", "workspace", "workspaces", "sites",
        ]
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        let found = Set(entries.filter { names.contains($0.lowercased()) }.map { home.appending(path: $0).path.onDisk })
        return found.filter { folder in
            (try? URL(filePath: folder).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        .sorted()
    }
}
