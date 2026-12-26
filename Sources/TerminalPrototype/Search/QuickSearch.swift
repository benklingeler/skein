import Foundation
import Observation

/// One line in the search panel.
struct SearchResult: Identifiable {
    /// What follows when it is chosen.
    enum Step {
        /// Closes the panel, then does it.
        case finish(() -> Void)
        /// Goes on with another question in the same panel.
        case ask(QuickSearch)
    }

    let id: String
    let title: String
    var note = ""
    var symbol = ""
    /// Stands in place of the symbol.
    var mark: HostMark?
    /// The shortcut that does the same without the panel.
    var shortcut = ""
    /// Whether the title is something to type into a terminal.
    var isCode = false
    /// What Shift+Return and Option+Return do instead, once the panel is closed.
    var copy: (() -> Void)?
    var open: (() -> Void)?
    let choose: () -> Step
}

/// What the search panel looks through, what is typed in it, and what was found.
@Observable
final class QuickSearch {
    /// Longer lists take time to draw, and nobody reads them.
    static let limit = 200

    /// Stands in the empty field.
    let prompt: String
    /// What the keys do, below the list.
    let hint: String
    /// Said instead of a list when nothing is found, with the text or without one.
    let empty: (_ text: String) -> String
    /// Takes a result out of what is searched. Nil if that is not possible.
    let remove: ((SearchResult) -> Void)?

    var text = "" { didSet { if text != oldValue { search() } } }
    private(set) var results: [SearchResult] = []
    private(set) var selected = 0

    @ObservationIgnored private let find: (String) -> [SearchResult]

    init(
        prompt: String, hint: String, empty: @escaping (String) -> String = { _ in "Nothing found" },
        remove: ((SearchResult) -> Void)? = nil, find: @escaping (String) -> [SearchResult]
    ) {
        self.prompt = prompt
        self.hint = hint
        self.empty = empty
        self.remove = remove
        self.find = find
        search()
    }

    private func search() {
        results = Array(find(text.trimmingCharacters(in: .whitespaces)).prefix(Self.limit))
        selected = 0
    }

    /// The arrows start over at both ends.
    func move(by step: Int) {
        guard !results.isEmpty else { return }
        selected = (selected + step + results.count) % results.count
    }

    var selectedResult: SearchResult? { results.indices.contains(selected) ? results[selected] : nil }

    func removeSelected() {
        guard let remove, let result = selectedResult else { return }
        let place = selected
        remove(result)
        search()
        selected = max(0, min(place, results.count - 1))
    }
}

/// How well a name fits what was typed.
enum SearchRank {
    /// The best first, and in their old order where they fit equally well. Each word has to be somewhere.
    static func sort<Item>(_ items: [Item], by text: String, name: (Item) -> String, note: (Item) -> String) -> [Item] {
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return items }
        let found: [(index: Int, points: Int)] = items.indices.compactMap { index in
            points(words, name: name(items[index]), note: note(items[index])).map { (index, $0) }
        }
        return found.sorted { ($1.points, $0.index) < ($0.points, $1.index) }.map { items[$0.index] }
    }

    private static func points(_ words: [String], name: String, note: String) -> Int? {
        let (name, note) = (name.lowercased(), note.lowercased())
        let parts = name.split { !$0.isLetter && !$0.isNumber }
        let initials = String(parts.compactMap(\.first))
        var sum = 0
        for word in words {
            if name.hasPrefix(word) {
                sum += 4
            } else if parts.contains(where: { $0.hasPrefix(word) }) {
                sum += 3
            } else if word.count > 1, initials.hasPrefix(word) {
                sum += 3
            } else if name.contains(word) {
                sum += 2
            } else if note.contains(word) {
                sum += 1
            } else {
                return nil
            }
        }
        return sum
    }
}
