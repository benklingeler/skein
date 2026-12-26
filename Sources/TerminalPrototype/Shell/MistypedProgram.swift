import Foundation

/// Corrects the name of a program that the shell did not find. It needs no assistant and nothing leaves the Mac.
nonisolated enum MistypedProgram {
    /// With this status shells end a command that they did not find.
    static let notFound = 127

    static func correction(
        of command: String, output: String, path: String, used: [String], uses: ([String]) -> [Int]
    ) -> Suggestion? {
        guard let word = missing(in: output) else { return nil }
        // Only where the name stands as a word of its own. A script can also miss a program.
        let place = "(?<![^\\s|;&(])\(NSRegularExpression.escapedPattern(for: word))(?![^\\s|;&)])"
        guard let range = command.range(of: place, options: .regularExpression) else { return nil }
        let names = Set(used + programs(in: path)).subtracting([word]).sorted()
        guard let name = nearest(to: word, among: names, uses: uses) else { return nil }
        return Suggestion(
            command: command.replacingCharacters(in: range, with: name),
            explanation: "There is no program \"\(word)\". This runs \"\(name)\"."
        )
    }

    /// The name in the message of zsh, bash or fish.
    static func missing(in output: String) -> String? {
        let messages = [
            /command not found: (\S+)\s*$/.anchorsMatchLineEndings(),
            /: (\S+): command not found\s*$/.anchorsMatchLineEndings(),
            /Unknown command: '?([^\s']+)'?\s*$/.anchorsMatchLineEndings(),
        ]
        return messages.lazy.compactMap { output.matches(of: $0).last }.first.map { String($0.1) }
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
