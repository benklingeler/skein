import Foundation
import Observation

/// The menu of completions at the cursor of one terminal: what it offers for the line as it is now, and what the
/// keys do while it is open.
@Observable
final class CompletionMenu {
    enum Key {
        case tab, backTab, up, down, accept, escape
    }

    /// What fits the line, the best first.
    private(set) var completions: [Completion] = []
    /// Nil while the user only types: Return then runs the line as it is.
    private(set) var selected: Int?
    /// How many characters of the word are typed. The menu stands under its start.
    private(set) var typedCount = 0
    /// Counts the menus, because each one looks for its place once and then stays there.
    private(set) var number = 0

    var isOpen: Bool { !completions.isEmpty }

    @ObservationIgnored private var matches: CompletionMatches?
    @ObservationIgnored private var line = ShellLine(id: 0, text: "", cursor: 0)
    /// Whether the shell still waits for the line. Matches can arrive when it is already gone.
    @ObservationIgnored private var isEditing = true
    @ObservationIgnored private let edit: (ShellEdit) -> Void
    /// How often the user ran commands that begin with a text.
    @ObservationIgnored private let uses: ([String]) -> [Int]
    /// Finds completions for a program that the shell knows nothing about.
    @ObservationIgnored var completeUnknown: ((CompletionMatches) async -> [Completion])?
    @ObservationIgnored private var reading: Task<Void, Never>?

    /// Keys that wait until the shell has reported the characters typed right before them.
    @ObservationIgnored private var waiting: [Key] = []
    @ObservationIgnored private var isBehind = false
    @ObservationIgnored private var catchingUp: Task<Void, Never>?

    private static let limit = 200
    private static let patience = Duration.milliseconds(120)

    init(edit: @escaping (ShellEdit) -> Void, uses: @escaping ([String]) -> [Int] = { $0.map { _ in 0 } }) {
        self.edit = edit
        self.uses = uses
    }

    // MARK: - From the shell

    /// Matches for the line before this one can still be on their way.
    func lineStarted(_ line: ShellLine) {
        close()
        isEditing = true
        self.line = line
    }

    func lineAccepted() {
        close()
        isEditing = false
    }

    func lineChanged(to line: ShellLine) {
        guard line.id >= self.line.id else { return }
        self.line = line
        if matches != nil { update() }
        caughtUp()
    }

    func found(_ matches: CompletionMatches) {
        guard isEditing else { return }
        if matches.line.id > line.id { line = matches.line }
        // Matches for a line that is gone. While a word gets longer they still fit.
        guard goesOn(from: matches.line) else { return }
        reading?.cancel()
        guard !matches.unknownProgram.isEmpty, let completeUnknown else { return show(matches) }
        reading = Task { [weak self] in
            let more = await completeUnknown(matches)
            guard !Task.isCancelled, let self, isEditing, goesOn(from: matches.line) else { return }
            var all = matches
            all.completions = more + matches.completions
            show(all)
        }
    }

    func close() {
        reading?.cancel()
        catchingUp?.cancel()
        waiting = []
        isBehind = false
        matches = nil
        clear()
    }

    private func clear() {
        if !completions.isEmpty { completions = [] }
        if selected != nil { selected = nil }
    }

    private func show(_ matches: CompletionMatches) {
        self.matches = matches
        selected = nil
        number += 1
        update()
        guard matches.reason == .tab, isOpen else { return }
        completeTogether()
    }

    /// Whether the line still has everything that an earlier one had before its cursor.
    private func goesOn(from earlier: ShellLine) -> Bool {
        line.cursor >= earlier.cursor && line.scalars.count >= earlier.cursor
            && line.scalars[..<earlier.cursor] == earlier.scalars[..<earlier.cursor]
    }

    /// Where a completion starts in the line, and where it ends.
    private func range(of completion: Completion, in matches: CompletionMatches) -> (from: Int, to: Int) {
        (matches.line.cursor - completion.before, line.cursor + completion.after)
    }

    private func update() {
        guard let matches, goesOn(from: matches.line) else { return close() }
        var fitting: [(completion: Completion, fit: CompletionFit, place: Int)] = []
        for (place, completion) in matches.completions.enumerated() {
            let typed = line.text(from: range(of: completion, in: matches).from, to: line.cursor)
            guard let fit = CompletionFit(of: typed, in: completion.text)
                ?? CompletionFit(of: Self.lastPart(typed), in: completion.label)
            else { continue }
            fitting.append((completion, fit, place))
        }
        // Scattered letters are only a guess for when nothing else fits.
        if fitting.contains(where: { $0.fit != .scattered }) { fitting.removeAll { $0.fit == .scattered } }
        // A word that is already complete needs no menu.
        if fitting.count == 1, isTyped(fitting[0].completion, in: matches) { fitting = [] }
        guard !fitting.isEmpty else { return clear() }

        let uses = uses(fitting.map {
            line.text(from: 0, to: range(of: $0.completion, in: matches).from) + $0.completion.text
        })
        let sorted = zip(fitting, uses).sorted { one, other in
            (one.0.fit, -one.1, one.0.place) < (other.0.fit, -other.1, other.0.place)
        }
        let chosen = selected.flatMap { completions.indices.contains($0) ? completions[$0].id : nil }
        completions = sorted.prefix(Self.limit).map(\.0.completion)
        selected = selected.map { _ in completions.firstIndex { $0.id == chosen } ?? 0 }
        typedCount = Self.lastPart(line.text(from: range(of: completions[0], in: matches).from, to: line.cursor))
            .unicodeScalars.count
    }

    private func isTyped(_ completion: Completion, in matches: CompletionMatches) -> Bool {
        line.text(from: range(of: completion, in: matches).from, to: line.cursor) == completion.text
    }

    /// The part of a path that is still open, as the labels show only this one.
    private static func lastPart(_ typed: String) -> String {
        String(typed.split(separator: "/", omittingEmptySubsequences: false).last ?? "")
    }

    // MARK: - Keys

    /// Any key that the menu does not take. The shell reports a moment later what it did.
    func passed() {
        guard isOpen else { return }
        isBehind = true
        catchingUp?.cancel()
        catchingUp = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            if !Task.isCancelled { self?.caughtUp() }
        }
    }

    private func caughtUp() {
        catchingUp?.cancel()
        isBehind = false
        let keys = waiting
        waiting = []
        for key in keys { _ = handle(key) }
    }

    /// Whether the menu took the key.
    func handle(_ key: Key) -> Bool {
        guard isOpen else { return false }
        if isBehind, key == .tab || key == .accept && selected != nil {
            waiting.append(key)
            return true
        }
        switch key {
        case .tab:
            // The last one that is left is the one the user means.
            if let selected, completions.count > 1 { select(selected + 1) } else { completeTogether() }
        case .backTab: select((selected ?? 0) - 1)
        case .down: select((selected ?? -1) + 1)
        case .up:
            // Without a selection the key goes back in the history, as always.
            guard let selected else {
                close()
                return false
            }
            select(selected - 1)
        case .accept:
            guard let selected else {
                lineAccepted()
                return false
            }
            accept(completions[selected])
        case .escape: close()
        }
        return true
    }

    private func select(_ index: Int) {
        selected = (index + completions.count) % completions.count
    }

    func accept(_ completion: Completion) {
        guard let matches else { return }
        let (from, to) = range(of: completion, in: matches)
        // The space or slash may already be there.
        let hasEnd = !completion.end.isEmpty && line.text(from: to, to: min(to + 1, line.scalars.count)) == completion.end
        close()
        edit(.replace(line: line.id, from: from, to: to, text: completion.text + (hasEnd ? "" : completion.end)))
    }

    /// Does what Tab does in a shell: takes the only match, or types what all of them have in common.
    private func completeTogether() {
        guard let first = completions.first, let matches else { return }
        let (from, _) = range(of: first, in: matches)
        let typed = line.text(from: from, to: line.cursor)
        // Those that start like the word come first, and only they count if there are any.
        let starting = completions.filter { $0.before == first.before && $0.text.hasPrefix(typed) }
        if completions.count == 1 || starting.count == 1 && !typed.isEmpty {
            return accept(starting.first ?? first)
        }
        selected = 0
        guard first.after == 0, starting.count > 1 else { return }
        let common = starting.dropFirst().reduce(starting[0].text) { $0.commonPrefix(with: $1.text, options: .literal) }
        // Half of an escaped character is no text.
        guard common.count > typed.count, !common.hasSuffix("\\") else { return }
        edit(.replace(line: line.id, from: from, to: line.cursor, text: common))
    }
}
