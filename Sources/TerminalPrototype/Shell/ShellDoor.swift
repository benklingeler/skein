import AppKit

/// The way from the app into the line of a shell. zsh tells about every change of its line and takes texts from the
/// terminal. fish and bash can do neither. For them the app presses a key that no keyboard has, a moment after the
/// user typed. The shell then tells what is on its line and gets the changes of the app as the answer.
final class ShellDoor {
    /// ⌃⌥⇧⌘F12, as a terminal writes it.
    static let bell = "\u{1B}[24;16~"
    private static let delay = Duration.milliseconds(40)

    private(set) var shell = ShellKind.zsh
    /// Whether the keys of the user go into the line. A search in the history, for one, would end with the bell.
    private(set) var isOpen = false
    private var edits: [ShellEdit] = []
    private var ringing: Task<Void, Never>?
    /// Whether Control-C was the last key and the shell has not told an empty line since.
    private var isCancelling = false
    /// Whether the user typed for the next line before it started.
    private var isTypedAhead = false
    private let send: (String) -> Void

    init(send: @escaping (String) -> Void) {
        self.send = send
    }

    func lineStarted(in shell: ShellKind) {
        close()
        self.shell = shell
        isOpen = !shell.watchesItsLine
        if isOpen, isTypedAhead { ringSoon() }
        isTypedAhead = false
    }

    /// The last Return can have come before the line started. What was typed since is for the next line then.
    func commandStarted() {
        if ringing != nil { isTypedAhead = true }
        close()
    }

    private func close() {
        isOpen = false
        isCancelling = false
        edits = []
        ringing?.cancel()
        ringing = nil
    }

    func edit(_ edit: ShellEdit) {
        guard !shell.watchesItsLine else { return send(edit.keys) }
        isCancelling = false
        edits.append(edit)
        ring()
    }

    func ring() {
        ringing?.cancel()
        ringing = nil
        send(Self.bell)
    }

    private func ringSoon() {
        guard ringing == nil else { return }
        ringing = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            if !Task.isCancelled { self?.ring() }
        }
    }

    /// The changes for a shell that has just told its line. A Control-C that comes while fish does that only ends the
    /// telling and not the line, so the app empties it. The answer can get lost the same way.
    func takeEdits(for line: ShellLine) -> String {
        if line.scalars.isEmpty { isCancelling = false }
        if isCancelling { edits.append(.set("", line: line.id)) }
        defer { edits = [] }
        return edits.map(\.answer).joined()
    }

    enum Effect: Equatable {
        /// The line can be another one now.
        case changes
        /// It can be, but the bell would end what the key goes on with, such as a way through the history.
        case mayChange
        /// The line is given up. fish starts the next one without a new prompt.
        case cancels
        /// The keys after this one are not for the line, or the line is done.
        case leaves

        init(_ event: NSEvent, isVi: Bool, optionTypes: Bool) {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control])
            switch event.keyCode {
            case 36, 76: self = .leaves
            case 53: self = isVi ? .leaves : .mayChange
            case 48, 125, 126: self = .mayChange
            case 51, 115, 117, 119, 123, 124: self = .changes
            case _ where modifiers.contains(.command): self = .mayChange
            case _ where modifiers.contains(.control):
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "a", "b", "e", "f", "h", "k", "t", "u", "w", "y": self = .changes
                case "c": self = .cancels
                case "d", "g", "l", "n", "p": self = .mayChange
                default: self = .leaves
                }
            case _ where modifiers.contains(.option) && !optionTypes: self = .leaves
            default: self = .changes
            }
        }
    }

    /// Call it with every key that goes to the shell, before it goes there.
    func pressed(_ effect: Effect) {
        guard isOpen else {
            if effect != .mayChange { isTypedAhead = effect == .changes }
            return
        }
        isCancelling = effect == .cancels
        switch effect {
        case .leaves: close()
        case .mayChange: break
        case .changes, .cancels: ringSoon()
        }
    }
}
