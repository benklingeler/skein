import Foundation
import SkeinLink

/// What a shell tells the app, see Bundle/shell. The fields are separated by zero bytes.
nonisolated enum ShellMessage: Equatable, Sendable {
    /// Where the shell finds programs, the file with its history, and where the agent with the SSH keys is.
    case shell(path: String, history: String, keys: String? = nil)
    /// A new prompt waits for a line. With comments, a line that starts with # can be meant as one.
    case prompt(line: Int, isVi: Bool, hasComments: Bool, shell: ShellKind = .zsh)
    /// An old bash waits for a line. It tells nothing about that line and takes none from the app.
    case waiting
    /// The line or the place of the cursor in it changed.
    case line(ShellLine)
    case matches(CompletionMatches)
    /// A question on a line such as "# find large files", or nil for what to do about the last command. It comes with
    /// the exported variables, because the user's agents may need them to sign in.
    case ask(line: Int, question: String?, environment: [String: String])
    /// The user is done with the line.
    case accepted
    /// A command starts. The text is empty if it stays out of the history. The prompt is its last line.
    case started(command: String, prompt: String)
    case finished(CommandRecord)

    static let path = PaneLink.shellPath

    init?(_ body: Data) {
        var fields = Fields(body.split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) })
        switch fields.text() {
        case "shell":
            guard let path = fields.text(), let history = fields.text() else { return nil }
            self = .shell(path: path, history: history, keys: fields.text())
        case "prompt":
            guard let line = fields.number(), let keys = fields.text(), let comments = fields.text() else { return nil }
            self = .prompt(
                line: line, isVi: keys == "vi", hasComments: comments == "on",
                shell: fields.text().flatMap(ShellKind.init) ?? .zsh
            )
        case "waiting":
            self = .waiting
        case "line":
            guard let id = fields.number(), let cursor = fields.number(), let text = fields.text() else { return nil }
            self = .line(ShellLine(id: id, text: text, cursor: cursor))
        case "matches":
            guard let matches = CompletionMatches(&fields) else { return nil }
            self = .matches(matches)
        case "ask":
            guard let line = fields.number(), let kind = fields.text(), let question = fields.text() else { return nil }
            var environment: [String: String] = [:]
            while let name = fields.text(), let value = fields.text() { environment[name] = value }
            self = .ask(line: line, question: kind == "question" ? question : nil, environment: environment)
        case "accepted":
            self = .accepted
        case "started":
            guard let command = fields.text(), let prompt = fields.text() else { return nil }
            self = .started(command: command, prompt: prompt)
        case "finished":
            guard let code = fields.number(), let seconds = fields.text().flatMap(Double.init),
                  let directory = fields.text(), let command = fields.text()
            else { return nil }
            self = .finished(CommandRecord(
                command: command, directory: directory, date: .now, exitCode: code, seconds: seconds
            ))
        default:
            return nil
        }
    }

    struct Fields {
        private var rest: ArraySlice<String>

        init(_ all: [String]) {
            rest = all[...]
        }

        var isEmpty: Bool { rest.isEmpty }

        mutating func text() -> String? { rest.popFirst() }
        mutating func number() -> Int? { text().flatMap(Int.init) }
    }
}

nonisolated enum ShellKind: String, Sendable {
    case zsh, bash, fish

    /// Whether it tells about each change of its line without being asked.
    var watchesItsLine: Bool { self == .zsh }
}

/// The line at the prompt. The shells count characters as Unicode scalars, so everything here does too.
nonisolated struct ShellLine: Equatable, Sendable {
    let id: Int
    let scalars: [Unicode.Scalar]
    let cursor: Int

    init(id: Int, text: String, cursor: Int) {
        self.id = id
        scalars = Array(text.unicodeScalars)
        self.cursor = min(max(0, cursor), scalars.count)
    }

    var text: String { text(from: 0, to: scalars.count) }

    func text(from start: Int, to end: Int) -> String {
        guard start >= 0, start < end, end <= scalars.count else { return "" }
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars[start ..< end])
        return String(text)
    }
}

/// What to do with the line of a shell.
nonisolated enum ShellEdit: Equatable, Sendable {
    /// Replaces a part of the line, unless it has changed since.
    case replace(line: Int, from: Int, to: Int, text: String)
    /// Puts a text in place of the whole line, whatever it is by now or only if it still has this number.
    case set(String, line: Int? = nil)
    case run(String)
    /// Lets the shell ask what is on its line, or what to do about the last command.
    case ask(fix: Bool)

    /// The key that zsh waits for, and the message behind it. Everything but plain letters is written as a number, so
    /// that no part of it acts as a key.
    var keys: String {
        let message = switch self {
        case let .replace(line, from, to, text): "replace \(line) \(Self.encode(text)) \(from) \(to)"
        case let .set(text, line): "set \(line ?? 0) \(Self.encode(text))"
        case let .run(text): "run 0 \(Self.encode(text))"
        case let .ask(fix): "ask 0 \(fix ? "fix" : "question")"
        }
        return "\u{1B}[83;75~\(message)\u{1B}[201~"
    }

    /// The same for a shell that asks for it: the action, the number of the line, the start and the end of the part to
    /// replace and the text, each with a zero byte behind it.
    var answer: String {
        let fields = switch self {
        case let .replace(line, from, to, text): ["replace", "\(line)", "\(from)", "\(to)", text]
        case let .set(text, line): ["set", "\(line ?? 0)", "0", "0", text]
        case let .run(text): ["run", "0", "0", "0", text]
        case let .ask(fix): ["ask", "0", "0", "0", fix ? "fix" : "question"]
        }
        return fields.map { $0.replacing("\0", with: "") + "\0" }.joined()
    }

    private static func encode(_ text: String) -> String {
        text.utf8.map { byte in
            switch byte {
            case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
                 UInt8(ascii: "0") ... UInt8(ascii: "9"):
                String(UnicodeScalar(byte))
            default:
                "\\x" + (byte < 16 ? "0" : "") + String(byte, radix: 16)
            }
        }
        .joined()
    }
}

/// A command that ran in one of the terminals.
nonisolated struct CommandRecord: Codable, Equatable, Sendable {
    var command: String
    var directory: String?
    var date: Date
    var exitCode: Int?
    var seconds: Double?
}
