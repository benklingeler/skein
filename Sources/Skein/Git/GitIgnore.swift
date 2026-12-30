import Foundation

/// The list of files that git leaves alone.
nonisolated enum GitIgnore {
    static let file = ".gitignore"

    /// The line that means exactly this file or folder.
    static func pattern(for path: String) -> String {
        var pattern = "/" + path.replacing(#/[\\*?\[\]]/#) { "\\" + $0.output }
        // Spaces at the end of a line do not count without this.
        if pattern.hasSuffix(" ") { pattern.insert("\\", at: pattern.index(before: pattern.endIndex)) }
        return pattern
    }

    /// The text of the list with some lines more. The ones that it has already are not repeated.
    static func adding(_ patterns: [String], to text: String) -> String {
        let known = Set(text.split(whereSeparator: \.isNewline).map(String.init))
        let new = patterns.filter { !known.contains($0) }
        guard !new.isEmpty else { return text }
        let start = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
        return start + new.joined(separator: "\n") + "\n"
    }

    static func add(_ patterns: [String], in folder: String) throws {
        let file = URL(filePath: folder, directoryHint: .isDirectory).appending(path: file)
        let text = FileManager.default.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""
        try Data(adding(patterns, to: text).utf8).write(to: file)
    }

    /// Whether a file is one of those that usually hold passwords or keys.
    static func mayHoldSecrets(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name == ".env" || name.hasPrefix(".env.") || name.hasSuffix(".env") {
            return !["example", "sample", "template", "dist", "defaults"].contains { name.contains($0) }
        }
        return ["id_rsa", "id_ecdsa", "id_ed25519", ".netrc", ".pgpass", "credentials.json"].contains(name)
            || ["pem", "p12", "pfx", "key", "keystore", "jks"].contains((name as NSString).pathExtension)
            || name.contains("service-account") && name.hasSuffix(".json")
    }
}
