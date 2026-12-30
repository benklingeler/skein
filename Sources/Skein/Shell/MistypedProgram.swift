import Foundation

/// Corrects the name of a program that the shell did not find. It needs no assistant and nothing leaves the Mac.
nonisolated enum MistypedProgram {
    /// With this status shells end a command that they did not find.
    private static let notFound = 127
    private static let separators: Set<Character> = ["|", "&", ";", "\n"]

    /// Whether the status tells about each program of the command. Of several, it is often only about the last one.
    static func isCertain(_ command: String) -> Bool {
        !command.contains(where: separators.contains)
    }

    static func canExplain(status: Int?, of command: String) -> Bool {
        status == notFound || !isCertain(command)
    }

    /// Reads the output only for a word that is no program in the folders of the path.
    static func correction(
        of command: String, output: @autoclosure () -> String?, path: String, used: [String], uses: ([String]) -> [Int]
    ) -> Suggestion? {
        let folders = path.split(separator: ":")
        let unknown = programPlaces(in: command).filter { place in
            !folders.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(command[place])") }
        }
        guard !unknown.isEmpty, let output = output(), let (word, range) = missing(in: output).lazy.compactMap({ word in
            unknown.first { command[$0] == word }.map { (word, $0) }
        }).first else { return nil }
        let names = Set(used + programs(in: path)).subtracting([word]).sorted()
        guard let name = nearest(to: word, among: names, uses: uses) else { return nil }
        return Suggestion(
            command: command.replacingCharacters(in: range, with: name),
            explanation: "There is no program \"\(word)\". This runs \"\(name)\"."
        )
    }

    /// Where the names of programs stand. A script can also miss a program, which is not in the line.
    private static func programPlaces(in command: String) -> [Range<String.Index>] {
        let word = "[^\\s|;&()`'\"]+"
        let before = "\\w+=\\S*|time|nohup|env|exec|command|noglob|if|then|else|elif|while|until|do|not|and|or|!|\\{"
        let pattern = "(?:^|[|;&(`\\n])\\s*(?:(?:\(before))\\s+)*(\(word))(?=$|[\\s|;&)`])"
        let matches = try? NSRegularExpression(pattern: pattern)
            .matches(in: command, range: NSRange(command.startIndex..., in: command))
        return (matches ?? []).compactMap { Range($0.range(at: 1), in: command) }
    }

    /// The words that can be the missing name, those of the last message first. Shells write "zsh: command not found:
    /// gti" or "bash: gti: command not found", but in the language of the user, so only the colons are certain.
    static func missing(in output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).reversed().flatMap { line in
            line.split(separator: ": ").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.contains(" ") }
        }
    }

    /// The name with the fewest typing mistakes between it and the word. Of several, one with the same letters in
    /// another order wins, then the one that is used most.
    static func nearest(to word: String, among names: [String], uses: ([String]) -> [Int]) -> String? {
        let limit = word.count < 5 ? 1 : 2
        guard word.count > 1 else { return nil }
        let letters = word.sorted()
        let near = names.compactMap { name -> (name: String, mistakes: Int)? in
            guard abs(name.count - word.count) <= limit else { return nil }
            let count = mistakes(between: word, and: name)
            return count <= limit ? (name, count) : nil
        }
        let ranks = zip(near, uses(near.map(\.name))).map { entry, uses in
            (entry.mistakes, entry.name.sorted() == letters ? 0 : 1, -uses, entry.name)
        }
        return ranks.min { $0 < $1 }?.3
    }

    /// How many letters are wrong, missing, too many or swapped with the next one.
    static func mistakes(between first: String, and second: String) -> Int {
        let (a, b) = (Array(first), Array(second))
        var beforeLast: [Int] = []
        var last = Array(0 ... b.count)
        for i in a.indices {
            var row = [i + 1]
            for j in b.indices {
                var best = min(last[j + 1] + 1, row[j] + 1, last[j] + (a[i] == b[j] ? 0 : 1))
                if i > 0, j > 0, a[i] == b[j - 1], a[i - 1] == b[j] { best = min(best, beforeLast[j - 1] + 1) }
                row.append(best)
            }
            (beforeLast, last) = (last, row)
        }
        return last[b.count]
    }

    private static func programs(in path: String) -> [String] {
        path.split(separator: ":").flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: String(folder))) ?? []).filter {
                FileManager.default.isExecutableFile(atPath: "\(folder)/\($0)")
            }
        }
    }
}
