import Foundation
import Observation

/// The commands that ran in the terminals, with their folder, result and time. Kept in a file that only the user can
/// read. Older ones come from the history file of the shell and stay there.
@Observable
final class CommandHistory {
    /// The oldest first.
    private(set) var records: [CommandRecord] = []
    private var imported: [CommandRecord] = []

    /// What ran before the app kept its own list, then the list.
    var all: [CommandRecord] {
        guard let first = records.first else { return imported }
        return imported.filter { $0.date < first.date } + records
    }

    @ObservationIgnored var isSaving: Bool
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var importedFile: String?
    /// How often each beginning of a command ran, cut at the spaces, and which words followed it.
    @ObservationIgnored private var counts: [String: Int] = [:]
    @ObservationIgnored private var followers: [String: Set<String>] = [:]

    init(file: URL? = nil, limit: Int = 10000, isSaving: Bool = true) {
        self.file = file
        self.limit = limit
        self.isSaving = isSaving
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        let lines = data.split(separator: UInt8(ascii: "\n"))
        records = lines.suffix(limit).compactMap { try? decoder.decode(CommandRecord.self, from: $0) }
        records.forEach(count)
        if lines.count > limit + limit / 5 { rewrite() }
    }

    func add(_ record: CommandRecord) {
        guard !record.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        records.append(record)
        if records.count > limit { records.removeFirst(records.count - limit) }
        count(record)
        append(record)
    }

    /// Takes a command out of the list, each time it ran. The history file of the shell keeps it.
    func remove(_ command: String) {
        records.removeAll { $0.command == command }
        imported.removeAll { $0.command == command }
        recount()
        rewrite()
    }

    func clear() {
        records = []
        imported = []
        recount()
        rewrite()
    }

    // MARK: - What fits a line

    func uses(of lines: [String]) -> [Int] {
        lines.map { counts[Self.lastCommand(in: $0)] ?? 0 }
    }

    /// The words that followed this beginning of a command, the most used first.
    func words(after start: String) -> [String] {
        let start = Self.lastCommand(in: start)
        return (followers[start] ?? [])
            .sorted { (counts["\(start) \($1)"] ?? 0, $0) < (counts["\(start) \($0)"] ?? 0, $1) }
    }

    func hasRun(_ command: String) -> Bool { counts[command] != nil }

    /// The first words of the commands that worked, among them aliases and functions of the user.
    var workingPrograms: [String] {
        Set(records.filter { $0.exitCode == 0 && MistypedProgram.isCertain($0.command) }.compactMap {
            $0.command.split(separator: " ").first.map(String.init)
        }).sorted()
    }

    private func count(_ record: CommandRecord) {
        for part in record.command.prefix(1000).split(whereSeparator: { "|;&(\n".contains($0) }) {
            var start = ""
            for word in part.split(separator: " ").prefix(6) {
                // Parts of a quoted text are no words of their own.
                guard !word.contains(where: { "\"'`$\\".contains($0) }) else { break }
                let next = start.isEmpty ? String(word) : "\(start) \(word)"
                counts[next, default: 0] += 1
                if !start.isEmpty { followers[start, default: []].insert(String(word)) }
                start = next
            }
        }
    }

    private func recount() {
        counts = [:]
        followers = [:]
        all.forEach(count)
    }

    private static func lastCommand(in line: String) -> String {
        let part = line.split(omittingEmptySubsequences: false) { "|;&(\n".contains($0) }.last ?? ""
        return part.split(separator: " ").joined(separator: " ")
    }

    // MARK: - Files

    private func append(_ record: CommandRecord) {
        guard isSaving, let file, let line = try? JSONEncoder().encode(record) else { return }
        if !FileManager.default.fileExists(atPath: file.path) { return rewrite() }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + Data("\n".utf8))
    }

    private func rewrite() {
        guard let file else { return }
        guard isSaving || FileManager.default.fileExists(atPath: file.path) else { return }
        let encoder = JSONEncoder()
        let data = records.reduce(into: Data()) { data, record in
            guard let line = try? encoder.encode(record) else { return }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let copy = file.appendingPathExtension("new")
        guard FileManager.default.createFile(
            atPath: copy.path, contents: data, attributes: [.posixPermissions: 0o600]
        ) else { return }
        if rename(copy.path, file.path) != 0 { NSLog("The command history could not be saved: %d", errno) }
    }

    /// Reads the history file of the shell once, so that the first day has suggestions too.
    func readShellHistory(at path: String) async {
        guard !path.isEmpty, importedFile != path else { return }
        importedFile = path
        let found = await Task.detached { ShellHistoryFile.read(URL(filePath: path)) }.value
        imported = Array(found.suffix(limit))
        recount()
    }
}

/// The history file of zsh, also with the times of EXTENDED_HISTORY, or the one of bash or fish.
nonisolated enum ShellHistoryFile {
    static func read(_ file: URL) -> [CommandRecord] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        if file.deletingLastPathComponent().lastPathComponent == "fish" { return parseFish(data) }
        return file.lastPathComponent.contains("bash") ? parseBash(data) : parse(data)
    }

    /// "- cmd: " and the command, with "\n" for a line break, then "  when: " and the time.
    static func parseFish(_ data: Data) -> [CommandRecord] {
        var records: [CommandRecord] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            if line.hasPrefix("- cmd: ") {
                let parts = line.dropFirst(7).split(separator: "\\\\", omittingEmptySubsequences: false)
                let command = parts.map { $0.replacing("\\n", with: "\n") }.joined(separator: "\\")
                records.append(CommandRecord(command: command, date: .distantPast))
            } else if line.hasPrefix("  when: "), let seconds = Double(line.dropFirst(8)), !records.isEmpty {
                records[records.count - 1].date = Date(timeIntervalSince1970: seconds)
            }
        }
        return records
    }

    /// One command per line, each below a comment with its time if the user has set HISTTIMEFORMAT.
    static func parseBash(_ data: Data) -> [CommandRecord] {
        var date = Date.distantPast
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            if let match = line.wholeMatch(of: /#(\d{9,})/) {
                date = Date(timeIntervalSince1970: Double(match.1) ?? 0)
                return nil
            }
            defer { date = .distantPast }
            return CommandRecord(command: String(line), date: date)
        }
    }

    static func parse(_ data: Data) -> [CommandRecord] {
        let text = String(decoding: plain(data), as: UTF8.self)
        var records: [CommandRecord] = []
        var open = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // A backslash at the end stands for a line break inside the command.
            if line.hasSuffix("\\") {
                open += line.dropLast() + "\n"
                continue
            }
            let entry = open + line
            open = ""
            if let record = record(entry) { records.append(record) }
        }
        return records
    }

    private static func record(_ entry: String) -> CommandRecord? {
        guard let match = entry.prefixMatch(of: /: (\d+):(\d+);/) else {
            return entry.isEmpty ? nil : CommandRecord(command: entry, date: .distantPast)
        }
        let command = String(entry[match.range.upperBound...])
        guard !command.isEmpty else { return nil }
        return CommandRecord(
            command: command, date: Date(timeIntervalSince1970: Double(match.1) ?? 0), seconds: Double(match.2)
        )
    }

    /// zsh writes some bytes, among them parts of umlauts, as 0x83 and the byte with one bit turned.
    private static func plain(_ data: Data) -> Data {
        guard data.contains(0x83) else { return data }
        var result = Data(capacity: data.count)
        var isMarked = false
        for byte in data {
            if isMarked {
                result.append(byte ^ 32)
                isMarked = false
            } else if byte == 0x83 {
                isMarked = true
            } else {
                result.append(byte)
            }
        }
        return result
    }
}
