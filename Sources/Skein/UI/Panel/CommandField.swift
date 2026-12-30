import AppKit
import SwiftUI

/// A field without a frame that takes the keyboard when it appears. It hands over keys such as Return and the arrows.
struct CommandField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    var size: CGFloat = 13
    /// False leaves the key to the field.
    let onCommand: (Selector) -> Bool

    func makeNSView(context: Context) -> KeyboardField {
        let field = KeyboardField(string: text)
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.font = .systemFont(ofSize: size)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: KeyboardField, context: Context) {
        context.coordinator.view = self
        // An accent that waits for its letter is only in the field.
        let isComposing = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if !isComposing, field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(view: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var view: CommandField

        init(view: CommandField) {
            self.view = view
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { view.text = field.stringValue }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
            view.onCommand(command)
        }
    }
}
