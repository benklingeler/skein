import AppKit

/// Lies over a window and has the keyboard until another window takes it.
final class KeyPanel: NSPanel {
    private let onLostKeyboard: () -> Void
    private var observer: (any NSObjectProtocol)?
    /// Gets each key before the menus and the fields. True if it was for the panel.
    var onKey: ((NSEvent) -> Bool)?

    init(_ name: String, over window: NSWindow, onLostKeyboard: @escaping () -> Void) {
        self.onLostKeyboard = onLostKeyboard
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        // Only VoiceOver says it.
        title = name
        setAccessibilitySubrole(.dialog)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        appearance = window.effectiveAppearance
        // Stays while the user looks something up in another app.
        hidesOnDeactivate = false
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyboardMoved() }
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        takes(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type != .keyDown || !takes(event) { super.sendEvent(event) }
    }

    /// While an accent waits for its letter, the keys belong to the field.
    private func takes(_ event: NSEvent) -> Bool {
        (firstResponder as? NSTextView)?.hasMarkedText() != true && onKey?(event) == true
    }

    private func keyboardMoved() {
        if let key = NSApp.keyWindow, !holds(key) { onLostKeyboard() }
    }

    /// Its own popovers and questions keep it open.
    private func holds(_ window: NSWindow) -> Bool {
        window === self || window.sheetParent === self || window.parent.map(holds) == true
    }

    /// Fades out and gives the keyboard back to the window below.
    func dismiss() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        let hadKeyboard = NSApp.keyWindow.map(holds) == true
        let window = parent
        fadeOut()
        if hadKeyboard { window?.makeKey() }
    }
}
