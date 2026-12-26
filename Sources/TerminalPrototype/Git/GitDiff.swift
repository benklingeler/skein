import Foundation

/// The lines of one file that changed, with a few around them.
nonisolated struct GitDiff: Equatable, Sendable {
    struct Line: Identifiable, Equatable, Sendable {
        enum Kind: Sendable {
            case same, added, removed
            /// Lines above it are left out. The text is what git found around the next one, such as a function.
            case part
            /// What git says about the file, such as that its last line does not end.
            case note
        }

        let id: Int
        let kind: Kind
        let text: String
        var oldNumber: Int?
        var newNumber: Int?
    }

    private(set) var lines: [Line] = []
    private(set) var added = 0
    private(set) var removed = 0
    private(set) var isBinary = false
    /// How many lines are left out, because no one reads that many.
    private(set) var hidden = 0

    static let mostLines = 4000
    /// Longer ones come from programs, and drawing them would take long.
    private static let longestLine = 600

    init() {}

    /// Reads the output of "git diff" for one file.
    init(_ output: String) {
        var (old, new) = (0, 0)
        var isInside = false
        // A file from Windows ends its lines with two characters, which Swift counts as one.
        for line in output.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(Substring.init) {
            if line.hasPrefix("diff --git ") {
                isInside = false
            } else if let match = line.prefixMatch(of: /@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@ ?/) {
                isInside = true
                (old, new) = (Int(match.1) ?? 0, Int(match.2) ?? 0)
                // Nothing is left out above the first line.
                if max(old, new) > 1 { add(.part, line[match.range.upperBound...]) }
            } else if !isInside {
                if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { isBinary = true }
            } else {
                switch line.unicodeScalars.first {
                case "+":
                    add(.added, line.dropFirst(), new: new)
                    new += 1
                case "-":
                    add(.removed, line.dropFirst(), old: old)
                    old += 1
                case " ":
                    add(.same, line.dropFirst(), old: old, new: new)
                    (old, new) = (old + 1, new + 1)
                case "\\":
                    add(.note, line.dropFirst(2))
                default:
                    break
                }
            }
        }
    }

    /// A file that git does not know yet: all of it is new.
    init(newFile data: Data) {
        guard !data.prefix(8000).contains(0) else {
            isBinary = true
            return
        }
        let text = String(decoding: data, as: UTF8.self)
        var lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(Substring.init)
        if lines.last?.isEmpty == true { lines.removeLast() }
        for (index, line) in lines.enumerated() { add(.added, line, new: index + 1) }
    }

    private mutating func add(_ kind: Line.Kind, _ text: Substring, old: Int? = nil, new: Int? = nil) {
        switch kind {
        case .added: added += 1
        case .removed: removed += 1
        case .same, .part, .note: break
        }
        guard lines.count < Self.mostLines else { return hidden += 1 }
        var text = text.unicodeScalars.last == "\r" ? Substring(text.unicodeScalars.dropLast()) : text
        let isLong = text.unicodeScalars.count > Self.longestLine
        if isLong { text = Substring(text.unicodeScalars.prefix(Self.longestLine)) }
        lines.append(Line(
            id: lines.count, kind: kind, text: text.replacing("\t", with: "    ") + (isLong ? " …" : ""),
            oldNumber: old, newNumber: new
        ))
    }
}
