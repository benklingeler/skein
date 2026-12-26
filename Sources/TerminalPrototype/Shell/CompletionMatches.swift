import Foundation

/// One way to go on with the word at the cursor.
nonisolated struct Completion: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        case file, folder, option, command, value
    }

    /// What goes into the line, with quotes where the shell needs them.
    let text: String
    let label: String
    var note: String
    var kind: Kind
    /// What follows in the line, such as a space or the slash of a folder.
    var end: String
    /// The part of the line it replaces, counted back and forth from the cursor.
    let before: Int
    let after: Int

    var id: String { "\(before) \(text)" }
}

/// What the shell knows for one place in a line.
nonisolated struct CompletionMatches: Equatable, Sendable {
    enum Reason: String, Sendable {
        /// The user types and has not asked for anything.
        case typed
        case tab
    }

    let line: ShellLine
    let reason: Reason
    /// The path of the program in the line if the shell has no completions for it, else empty.
    let unknownProgram: String
    var completions: [Completion]

    init(line: ShellLine, reason: Reason, unknownProgram: String = "", completions: [Completion]) {
        self.line = line
        self.reason = reason
        self.unknownProgram = unknownProgram
        self.completions = completions
    }

    init?(_ fields: inout ShellMessage.Fields) {
        guard let id = fields.number(), let reason = fields.text().flatMap(Reason.init),
              let cursor = fields.number(), let text = fields.text(), let program = fields.text()
        else { return nil }
        line = ShellLine(id: id, text: text, cursor: cursor)
        self.reason = reason
        unknownProgram = program
        let isCommand = Self.isAtCommand(line)

        var found: [Completion] = []
        var titles: [String] = []
        var places: [String: Int] = [:]
        while fields.text() == "\u{1}" {
            guard let title = fields.text(), let before = fields.number(), let after = fields.number(),
                  let count = fields.number()
            else { return nil }
            // At the start of a command, names of variables are only in the way.
            let isWanted = !(isCommand && title == "parameter")
            for _ in 0 ..< count {
                guard let text = fields.text(), let label = fields.text(), let note = fields.text(),
                      let kind = fields.text(), let end = fields.text()
                else { return nil }
                guard isWanted, let completion = Self.completion(
                    text: text, label: label, note: note, kind: Completion.Kind(rawValue: kind), end: end,
                    isCommand: isCommand, before: before, after: after
                ) else { continue }
                // The same word can come from several sources, and only one of them may explain it.
                if let place = places[completion.id] {
                    if found[place].note.isEmpty { found[place].note = completion.note }
                } else {
                    places[completion.id] = found.count
                    found.append(completion)
                    titles.append(title)
                }
            }
        }
        // Without an explanation, the name of the group says at least what it is, unless it fits everything.
        for (index, title) in titles.enumerated()
            where !["values", "all commands"].contains(title) && found[index].note.isEmpty && found[index].kind != .file && found[index].kind != .folder {
            found[index].note = title
        }
        // zsh keeps programs in no order. A short name is the likely one: "git" before "git-cvsserver".
        completions = isCommand
            ? found.sorted { ($0.label.count, $0.label) < ($1.label.count, $1.label) } : found
    }

    private static func completion(
        text: String, label: String, note: String, kind: Completion.Kind?, end: String, isCommand: Bool, before: Int, after: Int
    ) -> Completion? {
        // Older completions bring the space after a word along.
        let word = text.hasSuffix("\\ ") ? text : String(text.reversed().drop { $0 == " " }.reversed())
        let label = label.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty, !label.isEmpty else { return nil }
        let kind = kind ?? (word.hasPrefix("-") ? .option : isCommand ? .command : .value)
        return Completion(
            text: word, label: label, note: note.trimmingCharacters(in: .whitespaces), kind: kind, end: word == text ? end : " ", before: before, after: after
        )
    }

    /// Whether the word at the cursor is the name of a program.
    private static func isAtCommand(_ line: ShellLine) -> Bool {
        let before = line.text(from: 0, to: line.cursor)
        let start = before.split(omittingEmptySubsequences: false) { "|;&(".contains($0) }.last ?? ""
        return !start.drop { $0 == " " }.contains(" ")
    }
}

/// How well a completion fits what is typed. The lower the better.
nonisolated enum CompletionFit: Int, Comparable {
    case start, startInAnyCase, wordStart, inside, scattered

    init?(of typed: String, in text: String) {
        if text.hasPrefix(typed) {
            self = .start
            return
        }
        let (typed, text) = (typed.lowercased(), text.lowercased())
        if text.hasPrefix(typed) {
            self = .startInAnyCase
        } else if let place = text.range(of: typed) {
            self = place.lowerBound == text.startIndex || !text[text.index(before: place.lowerBound)].isLetter
                ? .wordStart : .inside
        } else {
            // All typed characters in this order, as "chkt" in "checkout".
            var rest = text[...]
            for character in typed {
                guard let next = rest.firstIndex(of: character) else { return nil }
                rest = rest[rest.index(after: next)...]
            }
            guard text.first == typed.first else { return nil }
            self = .scattered
        }
    }

    static func < (one: Self, other: Self) -> Bool { one.rawValue < other.rawValue }
}
