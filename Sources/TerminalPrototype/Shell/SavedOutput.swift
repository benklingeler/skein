import Foundation

/// The output that terminals show again after a restart, in one file for each. The shell prints the file of its
/// terminal before the first prompt and deletes it.
final class SavedOutput {
    private nonisolated static let maximumLines = 2000
    private nonisolated static let marker = "Restored from "

    private let folder: URL

    /// In the folder with the data of the app.
    init(in folder: URL) {
        self.folder = folder.appending(path: "output", directoryHint: .isDirectory)
    }

    func file(for pane: UUID) -> URL { folder.appending(path: "\(pane.uuidString).txt") }

    func save(_ text: String, for pane: UUID, date: Date = .now) {
        guard !text.isEmpty else { return remove(pane) }
        let time = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .interface))
        let faint = "\u{1B}[2m", plain = "\u{1B}[0m"
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            let file = file(for: pane)
            // Output can hold secrets, so nobody else may read it.
            try Data("\(faint)\(text)\n\(Self.marker)\(time)\(plain)\n".utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            NSLog("The output of a terminal could not be saved: %@", error.localizedDescription)
        }
    }

    func remove(_ pane: UUID) {
        try? FileManager.default.removeItem(at: file(for: pane))
    }

    /// Deletes what belongs to no terminal any more.
    func keepOnly(_ panes: [UUID]) {
        let known = Set(panes.map { file(for: $0).lastPathComponent })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in files where !known.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    /// The end of what a terminal shows, without the prompt that waits there: the next shell brings its own.
    nonisolated static func text(of screen: String, line: String?) -> String {
        var lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        func dropBlankEnd() {
            while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
        }
        dropBlankEnd()
        if let line, let last = lines.popLast() {
            let prompt = (last.hasSuffix(line) ? String(last.dropLast(line.count)) : last)
                .trimmingCharacters(in: .whitespaces)
            // The upper lines of a prompt with several look like those above an earlier one.
            if !prompt.isEmpty, var above = lines.lastIndex(where: { $0.hasPrefix(prompt) }) {
                while above > 0, let last = lines.last, last == lines[above - 1], lines.count > above {
                    lines.removeLast()
                    above -= 1
                }
            }
        }
        dropBlankEnd()
        // Nothing happened since the last restart.
        while lines.last?.hasPrefix(marker) == true {
            lines.removeLast()
            dropBlankEnd()
        }
        return lines.suffix(maximumLines).joined(separator: "\n")
    }
}
