import Foundation

/// What to call a workspace: the name that a project gives itself, or a readable form of the folder's name.
nonisolated enum ProjectName {
    /// The best name first. The last one comes from the path alone.
    @concurrent
    static func proposals(for folder: String) async -> [String] {
        let url = URL(filePath: folder, directoryHint: .isDirectory).standardizedFileURL
        guard !ProjectIcon.places(for: folder).isEmpty else { return [fromPath(url)] }
        let names = [title(in: url), inProject(url), fromPath(url)].compactMap(\.self)
        return names.enumerated().filter { names.firstIndex(of: $0.element) == $0.offset }.map(\.element)
    }

    // MARK: - From the path

    /// "ticket-shop" becomes "Ticket Shop". A folder that is called the same in every project
    /// gets the folder around it in front, so "acme/website" becomes "Acme Website".
    static func fromPath(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        if folder.standardizedFileURL.path == home.standardizedFileURL.path { return "Home" }
        let name = readable(folder.lastPathComponent)
        let parent = folder.deletingLastPathComponent().standardizedFileURL
        guard isGeneric(name), parent.path.hasPrefix(home.standardizedFileURL.path + "/"),
              !isGeneric(parent.lastPathComponent), !collections.contains(parent.lastPathComponent.lowercased())
        else { return name }
        return join(readable(parent.lastPathComponent), name)
    }

    /// "Skein Site" for a folder "site" in the repository of Skein.
    private static func inProject(_ folder: URL) -> String? {
        let name = readable(folder.lastPathComponent)
        guard isGeneric(name), let root = ProjectIcon.places(for: folder.path).dropFirst().first else { return nil }
        return join(title(in: root) ?? fromPath(root), name)
    }

    private static func join(_ project: String, _ name: String) -> String {
        project.localizedCaseInsensitiveContains(name) ? project : "\(project) \(name)"
    }

    private static func readable(_ name: String) -> String {
        // A domain, a version or a hidden folder is a name of its own.
        guard !name.contains(".") else { return name }
        let words = name.split { "-_ ".contains($0) }.map(String.init)
        guard !words.isEmpty else { return name }
        guard name == name.lowercased() else { return words.joined(separator: " ") }
        return words.map { word in
            if let known = spellings[word] { return known }
            if word.wholeMatch(of: /v\d+/) != nil { return word }
            // Nobody can say it as a word, such as "crm" or "cf".
            if word.wholeMatch(of: /[b-df-hj-np-tv-xz]{2,3}/) != nil { return word.uppercased() }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    private static let spellings: [String: String] = {
        let short = "ai api aws ci cli etl html http json os poc qa seo ui url ux"
        var spellings = Dictionary(uniqueKeysWithValues: short.split(separator: " ").map { (String($0), $0.uppercased()) })
        spellings.merge(
            ["github": "GitHub", "gitlab": "GitLab", "ios": "iOS", "macos": "macOS", "src": "Src", "tmp": "Tmp"]
        ) { $1 }
        return spellings
    }()

    private static let generic: Set<String> = [
        "api", "app", "apps", "backend", "client", "code", "core", "demo", "docs", "extension", "frontend", "infra",
        "lib", "main", "mobile", "packages", "project", "scripts", "server", "site", "source", "sources", "src",
        "test", "tests", "tools", "ui", "web", "webapp", "website", "workspace",
    ]

    /// Folders that hold projects and say nothing about one.
    private static let collections: Set<String> = [
        "code", "desktop", "dev", "developer", "documents", "downloads", "git", "github", "gitlab", "projects",
        "repos", "repositories", "sites", "work", "workspaces",
    ]

    private static func isGeneric(_ name: String) -> Bool { generic.contains(name.lowercased()) }

    // MARK: - From the project

    private static let longest = 30

    /// The name in the settings of JetBrains editors, or the title of the README.
    private static func title(in folder: URL) -> String? {
        if let name = start(of: folder.appending(path: ".idea/.name")).flatMap(clean) { return name }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return entries.sorted().first { ["readme.md", "readme.markdown", "readme"].contains($0.lowercased()) }
            .flatMap { start(of: folder.appending(path: $0)) }
            .flatMap(title(ofReadme:))
    }

    /// The top of a file is enough and keeps a huge one out of memory.
    private static func start(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 16_384)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The first heading near the top. Without one, what the picture at the top says about itself.
    static func title(ofReadme text: String) -> String? {
        let text = text.replacing(/(?s)```.*?(?:```|$)/, with: "").replacing(/(?s)<!--.*?-->/, with: "")
        let top = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(40).joined(separator: "\n")
        let headings = [
            top.firstMatch(of: /(?m)^#[ \t]+(.+)$/).map { ($0.range.lowerBound, String($0.1)) },
            top.firstMatch(of: /(?m)^(\S.*)\n=+[ \t]*$/).map { ($0.range.lowerBound, String($0.1)) },
            top.firstMatch(of: /(?si)<h1[^>]*>(.*?)<\/h1>/).map { ($0.range.lowerBound, String($0.1)) },
        ].compactMap(\.self)
        if let heading = headings.min(by: { $0.0 < $1.0 }), let title = clean(heading.1) { return title }
        return pictureText(in: headings.first?.1 ?? top).flatMap(clean) ?? pictureText(in: top).flatMap(clean)
    }

    private static func pictureText(in text: String) -> String? {
        let html = text.firstMatch(of: /(?si)<img\s[^>]*?alt="([^"]+)"/).map { ($0.range.lowerBound, String($0.1)) }
        let markdown = text.firstMatch(of: /!\[([^\]]+)\]/).map { ($0.range.lowerBound, String($0.1)) }
        return [html, markdown].compactMap(\.self).min { $0.0 < $1.0 }?.1
            .replacing(/(?i)\s+(?:app[ -]?icon|icon|logo|banner|screenshot)$/, with: "")
    }

    /// Nil for what is no name: too long, a package identifier, a badge or the heading of a template.
    private static func clean(_ text: String) -> String? {
        var text = text
            .replacing(/!\[[^\]]*\]\([^)]*\)/, with: "")
            .replacing(/<[^>]+>/, with: "")
            .replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.1) }
            .replacing("&amp;", with: "&").replacing("&nbsp;", with: " ")
        text.removeAll { "`*#".contains($0) || $0.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0 == "\u{FE0F}" } }
        text = text.replacing(/(?i)^\s*welcome to\s+/, with: "")
        // What follows is a description.
        if let end = text.firstMatch(of: /\s[-|]\s|\s*[:\u{2013}\u{2014}]\s/) { text = String(text[..<end.range.lowerBound]) }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard 2 ... longest ~= text.count, text.contains(where: \.isLetter),
              // Such as "my-package", "@scope/name" or "edge", which the folder says as well.
              text.contains(" ") || text != text.lowercased() || text.contains("."),
              !text.contains(where: { "/@{}".contains($0) }), !text.contains(" + "),
              !isGeneric(text), text.firstMatch(of: noNames) == nil
        else { return nil }
        return text
    }

    private nonisolated(unsafe) static let noNames =
        /(?i)^(?:readme|overview|introduction|documentation|about|installation|getting started|untitled|to-?do|usage|changelog|license|ci|build|tests?|codecov|project (?:title|name))\b|\bstarter\b|create react app|\.md$|\bstatus$|\bversion$/
}
