import Observation

/// The search in one terminal and its scrollback. The engine finds the matches and reports them here.
@Observable
final class TerminalSearch {
    private(set) var isOpen = false
    /// Stays after the bar closes, so the next search starts with it.
    private(set) var needle = ""
    private(set) var total: Int?
    /// Counted from 0.
    private(set) var selected: Int?
    /// Rises when the field in the open bar should take the keyboard again.
    private(set) var keyboardRequests = 0

    /// The match to go to once the engine has found that many.
    @ObservationIgnored private var target: Int?
    @ObservationIgnored private let perform: (String) -> Void

    init(perform: @escaping (String) -> Void) {
        self.perform = perform
    }

    func open() {
        if isOpen {
            keyboardRequests += 1
        } else {
            isOpen = true
            if !needle.isEmpty { perform("search:\(needle)") }
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        (total, selected) = (nil, nil)
        perform("end_search")
    }

    func change(to text: String) {
        guard text != needle else { return }
        target = nil
        needle = text
        (total, selected) = (nil, nil)
        perform("search:\(text)")
    }

    /// Takes the selected text for the next search, as ⌘E does everywhere on the Mac. A search stays in one line.
    func use(_ selection: String) {
        guard let line = selection.split(whereSeparator: \.isNewline).first.map(String.init) else { return }
        if isOpen { change(to: line) } else { needle = line }
    }

    /// Opens the bar with a text and goes to one of its matches, counted from the end.
    func show(_ text: String, match index: Int) {
        close()
        needle = text
        target = index
        open()
    }

    /// The engine counts from the end, so the next match is the one above.
    func next() { move("next") }
    func previous() { move("previous") }

    private func move(_ direction: String) {
        guard !needle.isEmpty else { return open() }
        if !isOpen { open() }
        perform("navigate_search:\(direction)")
    }

    func found(total: Int?) {
        guard isOpen else { return }
        self.total = total
        guard let target, let total, total > target else { return }
        self.target = nil
        for _ in 0 ... target { perform("navigate_search:next") }
    }

    func moved(to selected: Int?) {
        if isOpen { self.selected = selected }
    }

    /// "3 of 12", "12 found" before the first step, or nil while there is nothing to say.
    var summary: String? {
        guard !needle.isEmpty, let total else { return nil }
        guard total > 0 else { return "Not found" }
        return selected.map { "\($0 + 1) of \(total)" } ?? "\(total) found"
    }
}
