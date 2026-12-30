import Foundation

/// The parts of an output that people use again: web addresses, files, commits, IDs and IP addresses.
nonisolated struct OutputPick: Equatable {
    enum Kind: Equatable {
        case web, file, folder, commit, id, address
    }

    let text: String
    let kind: Kind
    /// Without the line number of a file.
    let insertion: String

    init(_ text: String, _ kind: Kind, insertion: String? = nil) {
        self.text = text
        self.kind = kind
        self.insertion = insertion ?? text
    }

    var name: String {
        switch kind {
        case .web: "Web address"
        case .file: "File"
        case .folder: "Folder"
        case .commit: "Commit"
        case .id: "ID"
        case .address: "IP address"
        }
    }

    var symbol: String {
        switch kind {
        case .web: "link"
        case .file: "doc"
        case .folder: "folder"
        case .commit: "point.topleft.down.to.point.bottomright.curvepath"
        case .id: "number"
        case .address: "network"
        }
    }

    /// As one word for a shell, which would take a & or ? in a web address for its own.
    var quoted: String {
        guard insertion.wholeMatch(of: /[\p{L}\p{N}_@%+=:,.\/~^-]+/) == nil else { return insertion }
        // The shell only knows the home folder outside of quotes.
        let home = insertion.hasPrefix("~/") ? "~/" : ""
        return home + "'" + insertion.dropFirst(home.count).replacing("'", with: "'\\''") + "'"
    }

    /// Older output is rarely what the user means, and every word may have to be looked up on the disk.
    static let lineLimit = 2000

    /// Everything once, the newest first. The folder is the one that names of files count from.
    static func find(in text: String, folder: String) -> [OutputPick] {
        var seen = Set<Substring>()
        var found = Set<String>()
        var picks: [OutputPick] = []
        // As bytes, since most of a long output is only passed over.
        for line in text.utf8.split(separator: UInt8(ascii: "\n")).suffix(lineLimit).reversed() {
            for word in Substring(line).split(whereSeparator: { $0.isWhitespace || "\"'`<>|│".contains($0) }).reversed() {
                let word = trimmed(word)
                guard word.count > 1, seen.insert(word).inserted, let pick = pick(String(word), folder: folder),
                      found.insert(pick.text).inserted else { continue }
                picks.append(pick)
            }
        }
        return picks
    }

    /// Without the brackets around a word and the punctuation of its sentence.
    private static func trimmed(_ word: Substring) -> Substring {
        var word = word.drop { "([{,;".contains($0) }
        while let last = word.last {
            let opening: Character? = switch last {
            case ")": "("
            case "]": "["
            case "}": "{"
            default: nil
            }
            // One that belongs to the word has its opening one in it.
            let isLeftOver = opening.map { opening in word.count { $0 == last } > word.count { $0 == opening } }
            // A backslash is left over from a shell that quoted what came next.
            guard ".,;:!?\\".contains(last) || isLeftOver == true else { break }
            word = word.dropLast()
        }
        return word
    }

    private static func pick(_ word: String, folder: String) -> OutputPick? {
        // Most words are none of these, and the patterns take longer than the first look.
        if word.contains("://"), let match = word.firstMatch(of: /(?i)https?:\/\/[^\s]+/) {
            return OutputPick(String(match.0), .web)
        }
        if word.utf8.count == 36, UUID(uuidString: word) != nil { return OutputPick(word, .id) }
        if word.utf8.count(where: { $0 == UInt8(ascii: ".") }) == 3,
           let match = word.wholeMatch(of: /(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(:\d{1,5}|\/\d{1,2})?/),
           [match.1, match.2, match.3, match.4].allSatisfy({ Int($0).map { $0 < 256 } == true }) {
            return OutputPick(word, .address)
        }
        if let file = file(word, folder: folder) { return file }
        // git writes the two sides of a change like this.
        if word.hasPrefix("a/") || word.hasPrefix("b/"), let file = file(String(word.dropFirst(2)), folder: folder) {
            return file
        }
        // With a digit and a letter, so that neither "defaced" nor a year is one.
        let isHex = word.utf8.allSatisfy { byte in
            (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a") ... UInt8(ascii: "f")).contains(byte)
        }
        if (7 ... 40).contains(word.utf8.count), isHex, word.contains(where: \.isNumber), word.contains(where: \.isLetter) {
            return OutputPick(word, .commit)
        }
        return nil
    }

    /// Where the file or folder is.
    func path(in folder: String) -> String { Self.absolute(insertion, in: folder) }

    private static func absolute(_ path: String, in folder: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? expanded : ((folder + "/" + expanded) as NSString).standardizingPath
    }

    /// Only one that is there. Else every "and/or" would be a file.
    private static func file(_ word: String, folder: String) -> OutputPick? {
        guard word.contains(where: { $0.isLetter || $0.isNumber }), !word.hasPrefix("-") else { return nil }
        let match = word.contains(":") ? word.wholeMatch(of: /(.+?):\d+(:\d+)?/) : nil
        for path in [word, match.map { String($0.1) }].compactMap(\.self) {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: absolute(path, in: folder), isDirectory: &isFolder) {
                return OutputPick(word, isFolder.boolValue ? .folder : .file, insertion: path)
            }
        }
        return nil
    }
}
