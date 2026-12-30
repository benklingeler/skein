import Foundation

/// The text of a terminal in the way VoiceOver and other helpers of macOS ask for it: counted in UTF-16 units, with
/// line numbers and the place of the cursor.
nonisolated struct ReadableText: Equatable {
    /// More would make every question of a helper slow.
    static let rowLimit = 5000

    let text: String
    let cursor: Int

    /// The rest is the text from the row of the cursor on, as rows that are too long for the window have no line of
    /// their own in the text.
    init(_ text: String, fromCursorRow rest: String, column: Int) {
        self.text = text
        let (count, restCount) = (text.utf16.count, rest.utf16.count)
        let rowEnd = rest.prefix { !$0.isNewline }
        cursor = max(0, count - restCount) + min(rowEnd.prefix(max(0, column)).utf16.count, restCount)
    }

    var length: Int { text.utf16.count }

    func string(in range: NSRange) -> String? {
        guard range.location != NSNotFound, NSMaxRange(range) <= length else { return nil }
        return (text as NSString).substring(with: range)
    }

    /// Counted from 0.
    func line(at index: Int) -> Int {
        text.utf16.prefix(max(0, index)).count { $0 == 10 }
    }

    /// Without the line break at its end.
    func range(ofLine line: Int) -> NSRange {
        var start = 0
        for (number, part) in text.utf16.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
            if number == line { return NSRange(location: start, length: part.count) }
            start += part.count + 1
        }
        return NSRange(location: NSNotFound, length: 0)
    }

    /// The selected text, else the empty place of the cursor. The same text can stand above, so the last one counts.
    func range(ofSelection selection: String?) -> NSRange {
        if let selection, !selection.isEmpty {
            let range = (text as NSString).range(of: selection, options: [.backwards, .literal])
            if range.location != NSNotFound { return range }
        }
        return NSRange(location: cursor, length: 0)
    }
}
