import AppKit
import GhosttyTerminal

/// Ghostty's view, which lets the app look at a key before the terminal gets it, and has the menu of the app.
final class KeyedTerminalView: TerminalView {
    /// Returns whether the app took the key.
    var onKey: ((NSEvent) -> Bool)?
    /// Returns whether the app took the paste.
    var onPaste: (() -> Bool)?
    /// Called after a click that selected nothing.
    var onClick: (() -> Void)?
    /// The menu for a click with the right button. Nil leaves the click to the program in the terminal.
    var onMenu: (() -> NSMenu?)?
    var hasSelection: () -> Bool = { false }
    var readSelection: () -> String? = { nil }
    /// What tells this terminal apart from the others.
    var readTitle: () -> String? = { nil }
    var readText: () -> ReadableText = { ReadableText("", fromCursorRow: "", column: 0) }
    /// Where the menu was opened, in the window.
    private(set) var menuPoint = NSPoint.zero
    private var readable: (text: ReadableText, time: ContinuousClock.Instant)?

    var cursor = NSCursor.iBeam {
        didSet { if cursor != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    override func keyDown(with event: NSEvent) {
        // While an input method composes a character, its keys are its own.
        if !hasMarkedText(), onKey?(event) == true { return }
        super.keyDown(with: event)
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        Task { [weak self] in
            // Until the program has drawn what the key does.
            try? await Task.sleep(for: .milliseconds(50))
            self?.textChanged()
        }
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

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if !hasSelection() { onClick?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        menuPoint = event.locationInWindow
        guard let menu = onMenu?() else { return super.rightMouseDown(with: event) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func rightMouseUp(with event: NSEvent) {
        // The menu took the press.
        if onMenu?() == nil { super.rightMouseUp(with: event) }
    }

    /// For a click with Control.
    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        menuPoint = event.locationInWindow
        return onMenu?()
    }

    /// Selects what the command at a point in the window has printed. The engine does that for three clicks with
    /// Command. The release comes without it, as it would open a link there.
    func selectOutput(at point: NSPoint) {
        guard let press = mouseEvent(.leftMouseDown, at: point, .command),
              let release = mouseEvent(.leftMouseUp, at: point, [])
        else { return }
        for _ in 0 ..< 3 {
            super.mouseDown(with: press)
            super.mouseUp(with: release)
        }
    }

    /// Lets the engine look for a link at a point in the window, which it does while Command is held. It reports the
    /// link before "read" runs, and forgets it after. The pointer comes from outside, as the engine only looks when it
    /// enters another cell.
    func withLink<Result>(at point: NSPoint, read: () -> Result) -> Result {
        let outside = convert(NSPoint(x: bounds.minX - 5, y: bounds.maxY + 5), to: nil)
        func move(to point: NSPoint, _ modifiers: NSEvent.ModifierFlags) {
            if let event = mouseEvent(.mouseMoved, at: point, modifiers) { super.mouseMoved(with: event) }
        }
        move(to: outside, .command)
        move(to: point, .command)
        defer { move(to: outside, []) }
        return read()
    }

    private func mouseEvent(
        _ type: NSEvent.EventType, at point: NSPoint, _ modifiers: NSEvent.ModifierFlags
    ) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )
    }

    // MARK: - Services

    /// Offers the selected text to the services of macOS, and takes the text that one returns.
    override func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        let canSend = sendType == nil || (sendType == .string && hasSelection())
        let canTake = returnType == nil || returnType == .string
        return canSend && canTake ? self : super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    // MARK: - VoiceOver

    /// Several questions come at once, and each would read the whole text.
    private var content: ReadableText {
        if let readable, readable.time.duration(to: .now) < .milliseconds(200) { return readable.text }
        let text = readText()
        readable = (text, .now)
        return text
    }

    /// Lets VoiceOver read what is new.
    func textChanged() {
        readable = nil
        NSAccessibility.post(element: self, notification: .valueChanged)
        NSAccessibility.post(element: self, notification: .selectedTextChanged)
    }

    /// Only the shell can change what stands there. Helpers that are told so type the text instead.
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        let changes = [
            #selector(setAccessibilityValue), #selector(setAccessibilitySelectedText),
            #selector(setAccessibilitySelectedTextRange),
        ]
        return !changes.contains(selector) && super.isAccessibilitySelectorAllowed(selector)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityLabel() -> String? {
        ["Terminal", readTitle()].compactMap(\.self).joined(separator: ", ")
    }
    override func accessibilityValue() -> Any? { content.text }
    override func accessibilityNumberOfCharacters() -> Int { content.length }
    override func accessibilitySelectedText() -> String? { readSelection() }
    override func accessibilitySelectedTextRange() -> NSRange { content.range(ofSelection: readSelection()) }
    override func accessibilityInsertionPointLineNumber() -> Int { content.line(at: content.cursor) }
    override func accessibilityVisibleCharacterRange() -> NSRange { NSRange(location: 0, length: content.length) }
    override func accessibilityLine(for index: Int) -> Int { content.line(at: index) }
    override func accessibilityRange(forLine line: Int) -> NSRange { content.range(ofLine: line) }
    override func accessibilityString(for range: NSRange) -> String? { content.string(in: range) }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        content.string(in: range).map { NSAttributedString(string: $0) }
    }
}

extension KeyedTerminalView: @preconcurrency NSServicesMenuRequestor {
    func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard types.contains(.string), let selection = readSelection(), !selection.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(selection, forType: .string)
    }

    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        // Asks first if the text could run commands, as ⌘V does.
        pasteboard.string(forType: .string).map { pasteWithProtection(text: $0) } ?? false
    }
}

extension KeyedTerminalView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(copy(_:)) ? hasSelection() : true
    }
}
