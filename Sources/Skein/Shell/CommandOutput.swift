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

        func lastLine(where fits: (_ before: String) -> Bool) -> Int? {
            lines.lastIndex { line in
                guard let place = line.range(of: first) else { return false }
                return fits(line[..<place.lowerBound].trimmingCharacters(in: .whitespaces))
            }
        }
        // The shell cannot always tell what its prompt looks like. Then the sign before the command has to be the one
        // of the prompt at the end. Without a prompt the command stands alone, but so it does in the messages of fish.
        guard let start = lastLine(where: { !prompt.isEmpty && $0.hasSuffix(prompt) })
            ?? lastLine(where: { before in
                guard let sign = before.last, sign == next?.last else { return false }
                return !sign.isLetter && !sign.isNumber && sign != ":"
            })
            ?? lastLine(where: \.isEmpty)
        else { return nil }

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

    /// The command whose output goes on in the next lines, if it is one of these. The prompts are the lines in front
    /// of the commands, as far as the shell knew them.
    static func command(above text: String, next: [String], prompts: Set<String>, commands: Set<String>) -> String? {
        func parts(of line: Substring) -> (prompt: String, command: String?)? {
            Self.parts(of: line, prompts: prompts, commands: commands)
        }
        guard next.allSatisfy({ parts(of: Substring($0)) == nil }) else { return nil }
        var rest = text[...]
        while !rest.isEmpty {
            let start = rest.utf8.lastIndex(of: UInt8(ascii: "\n"))
            if let found = parts(of: start.map { rest[rest.utf8.index(after: $0)...] } ?? rest) {
                // The same prompt further down belongs to a command that the app does not know. Here too, what was typed
                // before the prompt came stands in front of it: "ls -lafruit $ ls -la".
                let typedAhead = found.command.map { found.prompt.commonPrefix(with: $0).count } ?? 0
                let prompts = Set([found.prompt, String(found.prompt.dropFirst(typedAhead))]).subtracting([""])
                let below = text[rest.endIndex...].split(separator: "\n").map(String.init) + next
                let isOver = below.contains { line in prompts.contains { isPrompt(line, like: $0) } }
                return isOver ? nil : found.command
            }
            rest = start.map { rest[..<$0] } ?? ""
        }
        return nil
    }

    /// How often the command stands behind a prompt.
    static func count(of command: String, in text: String, prompts: Set<String>) -> Int {
        text.split(separator: "\n").count { line in
            line.contains(command) && parts(of: line, prompts: prompts, commands: [command])?.command == command
        }
    }

    /// Nil for a line without a prompt. The command is nil if it is none of these.
    private static func parts(
        of line: Substring, prompts: Set<String>, commands: Set<String>
    ) -> (prompt: String, command: String?)? {
        func known(_ text: Substring) -> String? {
            let text = text.trimmingCharacters(in: .whitespaces)
            if commands.contains(text) { return text }
            // Some prompts have a second part at the right edge.
            guard let gap = text.range(of: "   ") else { return nil }
            return commands.contains(String(text[..<gap.lowerBound])) ? String(text[..<gap.lowerBound]) : nil
        }
        let line = line.trimmingCharacters(in: .whitespaces)
        if let prompt = prompts.filter({ !$0.isEmpty && line.hasPrefix($0) }).max(by: { $0.count < $1.count }) {
            return (prompt, known(line.dropFirst(prompt.count)))
        }
        // Of a prompt that its theme computes, or that the shell does not tell, only the sign before the command is
        // certain.
        return line.indices.lazy.filter { index in
            let sign = line[index]
            return !sign.isLetter && !sign.isNumber && !sign.isWhitespace && !":+-*#|\"'".contains(sign)
                && line[line.index(after: index)...].first == " "
        }.compactMap { index in
            known(line[line.index(after: index)...]).map { (String(line[...index]), $0) }
        }.first
    }

    /// What was typed while the command before still ran stands in front of the prompt too: "lsfruit $ ls -la".
    private static func isPrompt(_ line: String, like prompt: String) -> Bool {
        guard let place = line.range(of: prompt) else { return false }
        let rest = line[place.upperBound...]
        let typedAhead = line[..<place.lowerBound].trimmingCharacters(in: .whitespaces)
        return (rest.isEmpty || rest.first == " ") && rest.trimmingCharacters(in: .whitespaces).hasPrefix(typedAhead)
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
