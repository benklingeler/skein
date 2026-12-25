import Foundation
import Observation

/// A command that the user keeps under a name. Words in double braces, such as {{branch}}, are asked for each time.
nonisolated struct Snippet: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var command: String

    /// The names in braces, each once, in their order.
    var blanks: [String] {
        command.matches(of: Self.blank).reduce(into: []) { names, match in
            let name = Self.name(match)
            if !names.contains(name) { names.append(name) }
        }
    }

    /// The command with the values in place of the names. Names without a value stay.
    func filled(with values: [String: String]) -> String {
        command.replacing(Self.blank) { values[Self.name($0)] ?? String($0.0) }
    }

    /// Only plain words. Docker and others have braces of their own, such as {{.Names}} and {{json .}}.
    private static var blank: Regex<(Substring, Substring)> { /\{\{ *([A-Za-z][A-Za-z0-9_ -]*)\}\}/ }

    private static func name(_ match: Regex<(Substring, Substring)>.Match) -> String {
        match.1.trimmingCharacters(in: .whitespaces)
    }
}

/// The snippets in the order in which the user added them.
@Observable
final class SnippetStore {
    private(set) var snippets: [Snippet] = []
    /// What the settings window is asked to edit, a new one or one from the list.
    var draft: Snippet?

    @ObservationIgnored private let file: URL?

    init(file: URL? = nil) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        do {
            snippets = try JSONDecoder().decode([Snippet].self, from: data)
        } catch {
            NSLog("The snippets could not be read: %@", "\(error)")
            // The next change must not write over what the user may still repair.
            try? FileManager.default.moveItem(
                at: file, to: file.deletingPathExtension().appendingPathExtension("unreadable \(UUID().uuidString).json")
            )
        }
    }

    /// Adds a snippet, or puts it in place of the one with the same id. Without a name, it is called like its command.
    func save(_ snippet: Snippet) {
        var snippet = snippet
        snippet.name = snippet.name.trimmingCharacters(in: .whitespacesAndNewlines)
        snippet.command = snippet.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !snippet.command.isEmpty else { return }
        if snippet.name.isEmpty { snippet.name = snippet.command.firstLine ?? snippet.command }
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) {
            snippets[index] = snippet
        } else {
            snippets.append(snippet)
        }
        write()
    }

    func remove(_ id: Snippet.ID) {
        snippets.removeAll { $0.id == id }
        write()
    }

    private func write() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(snippets).write(to: file, options: .atomic)
            // A command can hold what others should not read.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            NSLog("The snippets could not be saved: %@", error.localizedDescription)
        }
    }
}
