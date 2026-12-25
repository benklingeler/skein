import AppKit
import GhosttyTerminal

/// Ghostty's view, which lets the app look at a key before the terminal gets it, and has the menu of the app.
final class KeyedTerminalView: TerminalView {
    /// Returns whether the app took the key.
    var onKey: ((NSEvent) -> Bool)?
    /// Returns whether the app took the paste.
    var onPaste: (() -> Bool)?
    /// The menu for a click with the right button. Nil leaves the click to the program in the terminal.
    var onMenu: (() -> NSMenu?)?
    var hasSelection: () -> Bool = { false }

    var cursor = NSCursor.iBeam {
        didSet { if cursor != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    override func keyDown(with event: NSEvent) {
        // While an input method composes a character, its keys are its own.
        if !hasMarkedText(), onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    /// Gives the terminal a key that was typed in another one.
    func receive(_ event: NSEvent) {
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        if onPaste?() != true { super.paste(sender) }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let menu = onMenu?() else { return super.rightMouseDown(with: event) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func rightMouseUp(with event: NSEvent) {
        // The menu took the press.
        if onMenu?() == nil { super.rightMouseUp(with: event) }
    }

    /// For a click with Control.
    override func menu(for _: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        return onMenu?()
    }
}

extension KeyedTerminalView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(copy(_:)) ? hasSelection() : true
    }
}
