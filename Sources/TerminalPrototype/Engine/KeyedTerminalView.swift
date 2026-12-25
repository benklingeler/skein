import AppKit
import GhosttyTerminal

/// Ghostty's view, which lets the app look at a key before the terminal gets it.
final class KeyedTerminalView: TerminalView {
    /// Returns whether the app took the key.
    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        // While an input method composes a character, its keys are its own.
        if !hasMarkedText(), onKey?(event) == true { return }
        super.keyDown(with: event)
    }
}
