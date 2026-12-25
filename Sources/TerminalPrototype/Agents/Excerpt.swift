import Foundation

extension String {
    /// The first line that says something, without Markdown, for a notice or a card.
    var excerpt: String? {
        let lines = split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
        guard let line = lines.first(where: { !$0.hasPrefix("#") }) ?? lines.first else { return nil }
        let text = line.replacing(/^(?:#+|[-*>]|\d+\.)\s+/, with: "")
        let plain = (try? AttributedString(
            markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )).map { String($0.characters) } ?? text
        return plain.shortened
    }

    /// The first line, for a command that must be shown as it is.
    var firstLine: String? {
        split(whereSeparator: \.isNewline).first.map { String($0).shortened }
    }

    private var shortened: String { count > 200 ? prefix(199) + "…" : self }
}
