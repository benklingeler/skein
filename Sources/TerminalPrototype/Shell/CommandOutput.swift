import Foundation

/// Finds what a command printed in the text of a terminal. The terminal itself does not tell where a command starts.
nonisolated enum CommandOutput {
    /// The output of the last command. The prompt is the line in front of the command, as far as the shell knew it.
    /// While the shell waits for the next line, its prompt is at the end and does not belong to the output.
    static func last(in screen: String, prompt: String, command: String, isAtPrompt: Bool) -> String? {
        guard let first = command.split(whereSeparator: \.isNewline).first.map(String.init), !first.isEmpty else {
            return nil
        }
        var lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while let last = lines.last, isBlank(last) { lines.removeLast() }
        let prompt = prompt.withoutEscapes.trimmingCharacters(in: .whitespaces)
        let next = isAtPrompt ? lines.last.map { $0.trimmingCharacters(in: .whitespaces) } : nil

        guard let start = lines.lastIndex(where: { line in
            guard let place = line.range(of: first) else { return false }
            let before = line[..<place.lowerBound].trimmingCharacters(in: .whitespaces)
            if !prompt.isEmpty, before.hasSuffix(prompt) { return true }
            // The shell cannot always tell what its prompt looks like. Then the sign before the command has to be the
            // one of the prompt at the end.
            guard let sign = before.last, let nextSign = next?.last else { return before.isEmpty }
            return sign == nextSign && !sign.isLetter && !sign.isNumber && sign != ":"
        }) else { return nil }

        var output = Array(lines[(start + command.split(whereSeparator: \.isNewline).count)...])
        if isAtPrompt {
            if !output.isEmpty { output.removeLast() }
            // The upper lines of a prompt with several look like those above the command.
            var above = start - 1
            while above >= 0, let last = output.last, last == lines[above] {
                output.removeLast()
                above -= 1
            }
        }
        while let last = output.last, isBlank(last) { output.removeLast() }
        return output.joined(separator: "\n")
    }

    /// The last lines, few enough for a question.
    static func end(of output: String, lines: Int = 60, characters: Int = 4000) -> String {
        String(output.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines)
            .joined(separator: "\n").suffix(characters))
    }

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }
}
