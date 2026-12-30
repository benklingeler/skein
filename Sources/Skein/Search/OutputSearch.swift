import Foundation

/// The text of one terminal, ready to be searched with every key. Capital letters count like small ones, as in the
/// find bar.
nonisolated struct OutputSearch {
    struct Match: Equatable {
        let line: String
        /// How many matches come after this one. The find bar counts from the end.
        let later: Int
    }

    private let text: [UInt8]
    private let lowercased: [UInt8]

    init(_ text: String) {
        self.text = Array(text.utf8)
        lowercased = self.text.map(Self.lowercase)
    }

    private static func lowercase(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }

    /// The last lines with the text, the newest first. A line with several matches stands there once, for its last one.
    func matches(_ needle: String, limit: Int) -> [Match] {
        let needle = needle.utf8.map(Self.lowercase)
        guard !needle.isEmpty, limit > 0 else { return [] }
        let places = places(of: needle)
        var matches: [Match] = []
        var end = text.count + 1
        for (later, place) in places.reversed().enumerated() where place < end {
            let start = lowercased[..<place].lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? 0
            let stop = lowercased[place...].firstIndex(of: UInt8(ascii: "\n")) ?? text.count
            end = start
            let line = String(decoding: text[start ..< stop], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            matches.append(Match(line: line, later: later))
            if matches.count == limit { break }
        }
        return matches
    }

    private func places(of needle: [UInt8]) -> [Int] {
        var places: [Int] = []
        lowercased.withUnsafeBytes { text in
            guard let base = text.baseAddress else { return }
            var start = 0
            while start + needle.count <= text.count,
                  let found = memmem(base + start, text.count - start, needle, needle.count) {
                let place = found - UnsafeMutableRawPointer(mutating: base)
                places.append(place)
                start = place + needle.count
            }
        }
        return places
    }
}
