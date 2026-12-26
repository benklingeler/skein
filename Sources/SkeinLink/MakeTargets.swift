import Foundation

/// The targets in the Makefile of a folder. make itself is not asked, as it can run commands while it reads the file.
struct MakeTargets {
    let words: [ProgramCompletion.Word]

    init(in folder: URL) {
        let file = ["GNUmakefile", "makefile", "Makefile"].lazy.compactMap {
            try? String(contentsOf: folder.appending(path: $0), encoding: .utf8)
        }.first
        self.init(file ?? "")
    }

    /// Many files explain a target behind two number signs: "test: build ## Run the tests".
    init(_ text: String) {
        var words: [ProgramCompletion.Word] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let match = line.firstMatch(of: /^([A-Za-z0-9][^:=#$%\t]*):(?![:=])([^#]*)(?:##\s*(.*))?/) else { continue }
            for name in match.1.split(separator: " ") where !words.contains(where: { $0.text == name }) {
                words.append(.init(text: String(name), note: match.3.map { String($0.prefix(120)) } ?? "make target"))
            }
        }
        self.words = words
    }
}
