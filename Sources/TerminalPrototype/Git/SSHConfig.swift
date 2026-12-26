import Foundation

/// The names for other computers in ~/.ssh/config. Someone with two accounts on one host has two names for it, each
/// with a key of its own.
nonisolated struct SSHConfig: Equatable, Sendable {
    private struct Block: Equatable {
        /// Empty for one that applies under conditions that only ssh can check.
        var patterns: [String]
        var hostName: String?
    }

    private var blocks: [Block] = [Block(patterns: ["*"])]

    init(_ text: String = "") {
        read(text, folder: nil, depth: 0)
    }

    static func load(from file: URL = .homeDirectory.appending(path: ".ssh/config")) -> SSHConfig {
        var config = SSHConfig()
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            config.read(text, folder: file.deletingLastPathComponent(), depth: 0)
        }
        return config
    }

    private mutating func read(_ text: String, folder: URL?, depth: Int) {
        for line in text.split(whereSeparator: \.isNewline) {
            guard let match = line.wholeMatch(of: /\s*([A-Za-z]+)(?:\s*=\s*|\s+)(.*?)\s*/) else { continue }
            let value = String(match.2)
            switch match.1.lowercased() {
            case "host":
                blocks.append(Block(patterns: Self.words(value)))
            case "match":
                blocks.append(Block(patterns: value.lowercased() == "all" ? ["*"] : []))
            case "hostname":
                // The first one counts.
                if blocks[blocks.count - 1].hostName == nil {
                    blocks[blocks.count - 1].hostName = Self.words(value).first
                }
            case "include":
                guard let folder, depth < 4 else { continue }
                for file in Self.words(value).flatMap({ Self.files($0, in: folder) }) {
                    if let text = try? String(contentsOf: file, encoding: .utf8) {
                        read(text, folder: folder, depth: depth + 1)
                    }
                }
            default:
                break
            }
        }
    }

    private static func words(_ value: String) -> [String] {
        value.matches(of: /"([^"]*)"|(\S+)/).map { String($0.1 ?? $0.2 ?? "") }
    }

    /// The last part of the path can have wildcards.
    private static func files(_ path: String, in folder: URL) -> [URL] {
        let file = URL(filePath: (path as NSString).expandingTildeInPath, relativeTo: folder)
        let name = file.lastPathComponent
        guard name.contains(where: { "*?".contains($0) }) else { return [file] }
        let files = try? FileManager.default.contentsOfDirectory(
            at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil
        )
        return (files ?? []).filter { matches(name, $0.lastPathComponent) }.sorted { $0.path < $1.path }
    }

    /// The computer that a name stands for, or the name itself. Ssh only knows a name with the same capital letters.
    func hostName(of name: String) -> String {
        let found = blocks.first { $0.hostName != nil && Self.applies($0.patterns, to: name) }?.hostName
        return (found?.replacing("%h", with: name) ?? name).lowercased()
    }

    /// Every name for a computer, in the order of the file.
    func names(of host: String) -> [String] {
        var seen = Set<String>()
        return blocks.flatMap(\.patterns)
            .filter { name in !name.contains { "*?!".contains($0) } && hostName(of: name) == host }
            .filter { seen.insert($0).inserted }
    }

    private static func applies(_ patterns: [String], to name: String) -> Bool {
        guard !patterns.contains(where: { $0.hasPrefix("!") && matches(String($0.dropFirst()), name) }) else { return false }
        return patterns.contains { matches($0, name) }
    }

    /// Whether a text fits a pattern in which * stands for any characters and ? for one.
    private static func matches(_ pattern: String, _ text: String) -> Bool {
        fnmatch(pattern, text, 0) == 0
    }
}
