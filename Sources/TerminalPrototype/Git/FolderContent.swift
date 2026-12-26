import Foundation

/// What the first commit of a folder would take. Reading it changes nothing in the folder.
nonisolated struct FolderContent: Equatable, Sendable {
    /// Something that usually stays out of a repository.
    struct Suspect: Identifiable, Hashable, Sendable {
        enum Reason: Hashable, Sendable {
            /// Programs download or build it again at any time.
            case made
            /// It can hold passwords or keys.
            case secret
            /// Hosts refuse files of this size.
            case large(Int)
            /// It would only be a link to a commit that nobody else has.
            case repository
        }

        /// The line for the list of files that git leaves alone.
        let pattern: String
        let name: String
        let reason: Reason

        var id: String { pattern }
    }

    /// How many files there are without the suspects.
    var files = 0
    var suspects: [Suspect] = []
    var hasReadme = false

    var isEmpty: Bool { files == 0 && suspects.isEmpty }

    /// GitHub and GitLab take no file above this size.
    private static let mostBytes = 100_000_000

    /// Always made by a program.
    private static let made = [
        "node_modules/", ".venv/", "venv/", "__pycache__/", ".pytest_cache/", ".mypy_cache/", ".ruff_cache/", "DerivedData/",
        ".build/", ".gradle/", ".dart_tool/", ".terraform/", ".next/", ".nuxt/", ".svelte-kit/", ".turbo/", ".wrangler/",
        ".parcel-cache/", ".DS_Store",
    ]
    /// Made by a program if one of these files is beside it.
    private static let builds = [
        "dist/": ["package.json"], "build/": ["package.json", "build.gradle", "build.gradle.kts"],
        "target/": ["Cargo.toml", "pom.xml"], "Pods/": ["Podfile"], "vendor/": ["composer.json"],
    ]

    @concurrent
    static func read(_ folder: String, with git: GitProgram) async throws -> FolderContent {
        var place: [String] = []
        let stand = FileManager.default.temporaryDirectory.appending(path: "skein-\(UUID().uuidString)").path
        if GitFolder(root: folder) == nil {
            // Git only looks into a folder that has a repository, so an empty one outside of it stands in.
            try await git.run(["init", "--quiet", "--bare", "--template=", stand], in: "/")
            place = ["--git-dir=\(stand)", "--work-tree=\(folder)"]
        }
        defer { try? FileManager.default.removeItem(atPath: stand) }

        let patterns = Set(made + builds.keys)
        // Git also names a folder that has nothing else in it.
        let new = try await list(
            ["--others", "--ignored", "--directory"] + patterns.flatMap { ["--exclude", $0] }, place, folder, git
        )
        .filter { patterns.contains(pattern($0)) }
        let ignored = await Set((git.answer(
            place + ["check-ignore", "-z", "--stdin"], in: folder, input: new.joined(separator: "\0")
        ) ?? "").split(separator: "\0").map(String.init))
        let old = try await added(Array(patterns), in: folder, place: place, with: git).compactMap { whole($0, patterns) }
        let found = Set(new.filter { !ignored.contains($0) } + old)
        let left = Dictionary(grouping: found, by: pattern).flatMap { pattern, paths in
            let made = paths.filter { isMade($0, in: folder) }
            // Something of the user can have the same name elsewhere.
            return made.count == paths.count
                ? [Suspect(pattern: pattern, name: name(pattern), reason: .made)]
                : made.map { Suspect(pattern: GitIgnore.pattern(for: $0), name: ($0 as NSString).standardizingPath, reason: .made) }
        }
        .sorted { $0.pattern < $1.pattern }

        let files = try await list(
            ["--cached", "--others", "--exclude-standard"] + left.flatMap { ["--exclude", $0.pattern] }, place, folder, git
        )
        let known = try await Set(added(left.map(\.pattern), in: folder, place: place, with: git))
        var content = FolderContent(suspects: left)
        for file in files where !known.contains(file) {
            if let suspect = suspect(file, in: folder) {
                if !content.suspects.contains(suspect) { content.suspects.append(suspect) }
            } else {
                content.files += 1
                if file.lowercased().wholeMatch(of: /readme(\.[a-z]+)?/) != nil { content.hasReadme = true }
            }
        }
        return content
    }

    /// The files that someone added with git already, although one of these lines means them. For those, the list of
    /// git does not count.
    static func added(
        _ patterns: [String], in folder: String, place: [String] = [], with git: GitProgram
    ) async throws -> [String] {
        guard !patterns.isEmpty else { return [] }
        return try await list(["--cached", "--ignored"] + patterns.flatMap { ["--exclude", $0] }, place, folder, git)
    }

    private static func list(
        _ arguments: [String], _ place: [String], _ folder: String, _ git: GitProgram
    ) async throws -> [String] {
        try await git.run(place + ["ls-files", "-z"] + arguments, in: folder).split(separator: "\0").map(String.init)
    }

    private static func name(_ path: String) -> String { path.folderName }

    private static func pattern(_ path: String) -> String { name(path) + (path.hasSuffix("/") ? "/" : "") }

    /// The part of a path that one of the lines means, such as "web/node_modules/" for a file deep inside of it.
    private static func whole(_ file: String, _ patterns: Set<String>) -> String? {
        let parts = file.split(separator: "/").map(String.init)
        return parts.indices.lazy.map { index in
            parts[...index].joined(separator: "/") + (index < parts.count - 1 ? "/" : "")
        }
        .first { patterns.contains(pattern($0)) }
    }

    private static func isMade(_ path: String, in folder: String) -> Bool {
        guard let signs = builds[pattern(path)] else { return true }
        let parent = URL(filePath: folder).appending(path: path).deletingLastPathComponent()
        return signs.contains { FileManager.default.fileExists(atPath: parent.appending(path: $0).path) }
    }

    private static func suspect(_ file: String, in folder: String) -> Suspect? {
        let details = try? FileManager.default.attributesOfItem(atPath: folder + "/" + file)
        // Git names a repository with a slash at the end, unless someone added it already. Submodules are meant to be there.
        let isNew = file.hasSuffix("/")
        if isNew || details?[.type] as? FileAttributeType == .typeDirectory {
            guard isNew || !FileManager.default.fileExists(atPath: folder + "/.gitmodules") else { return nil }
            return Suspect(pattern: GitIgnore.pattern(for: isNew ? file : file + "/"), name: name(file), reason: .repository)
        }
        if GitIgnore.mayHoldSecrets(file) {
            // The same name means the same everywhere in the folder.
            let isCommon = name(file).hasPrefix(".env")
            return Suspect(pattern: isCommon ? name(file) : GitIgnore.pattern(for: file), name: name(file), reason: .secret)
        }
        guard let size = details?[.size] as? Int, size > mostBytes else { return nil }
        return Suspect(pattern: GitIgnore.pattern(for: file), name: name(file), reason: .large(size))
    }
}
