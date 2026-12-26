import AppKit
import SwiftUI

/// A field for the name of a workspace or terminal that takes the keyboard and selects the old name when it appears.
/// Return and a click elsewhere keep the new name, Escape drops it.
struct RenameField: NSViewRepresentable {
    let label: String
    let name: String
    /// What an empty field stands for.
    let placeholder: String
    /// Whether the name is only offered, so that it counts without a change too.
    var isOffer = false
    /// Gets no name after Escape or without a change, as a program can have set another title by then. The keyboard is free unless a click already gave it to something else.
    let finish: (_ name: String?, _ isKeyboardFree: Bool) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = KeyboardField(string: name)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(label)
        field.font = .systemFont(ofSize: 12, weight: .semibold)
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.placeholderString != placeholder { field.placeholderString = placeholder }
        context.coordinator.finish = finish
    }

    func makeCoordinator() -> Coordinator { Coordinator(unchanged: isOffer ? nil : name, finish: finish) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var finish: (String?, Bool) -> Void
        private let unchanged: String?
        private var isDone = false

        init(unchanged: String?, finish: @escaping (String?, Bool) -> Void) {
            self.unchanged = unchanged
            self.finish = finish
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline): end(textView.string, isKeyboardFree: true)
            case #selector(NSResponder.cancelOperation): end(nil, isKeyboardFree: true)
            default: return false
            }
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            end((notification.object as? NSTextField)?.stringValue, isKeyboardFree: false)
        }

        /// Removing the field ends its editing once more.
        private func end(_ name: String?, isKeyboardFree: Bool) {
            guard !isDone else { return }
            isDone = true
            finish(name == unchanged ? nil : name, isKeyboardFree)
        }
    }
}

/// Takes the keyboard and selects its text when it appears.
final class KeyboardField: NSTextField {
    /// The run loop is in its default mode only once the menu that opened the field is gone.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.takeKeyboard() }
        }
    }

    func takeKeyboard() {
        window?.makeFirstResponder(self)
    }
}
