import AppKit
import SwiftUI

/// Searches the terminal it lies on. Return goes on to the next match, Shift+Return back, Escape closes it.
struct FindBar: View {
    static let height: CGFloat = 34

    let search: TerminalSearch
    /// Closes the bar and gives the keyboard back to the terminal.
    let close: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            FindField(search: search, close: close)
                .padding(.leading, 6)
            if let summary = search.summary {
                Text(summary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color.brandMuted)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .transition(.opacity)
            }
            IconButton(label: "Previous Match", symbol: "chevron.down", action: search.previous)
            IconButton(label: "Next Match", symbol: "chevron.up", action: search.next)
            IconButton(label: "Close", symbol: "xmark", action: close)
        }
        .fades(with: search.summary == nil)
        .padding(.horizontal, 5)
        .frame(height: Self.height)
        .background(Color.brandSelection, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brandLine) }
    }
}

private struct FindField: NSViewRepresentable {
    let search: TerminalSearch
    let close: () -> Void

    func makeNSView(context: Context) -> KeyboardField {
        let field = KeyboardField(string: search.needle)
        field.placeholderString = "Find in this terminal"
        field.setAccessibilityLabel("Find in this terminal")
        field.font = .systemFont(ofSize: 13)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        context.coordinator.answered = search.keyboardRequests
        return field
    }

    func updateNSView(_ field: KeyboardField, context: Context) {
        guard context.coordinator.answered != search.keyboardRequests else { return }
        context.coordinator.answered = search.keyboardRequests
        field.takeKeyboard()
    }

    func makeCoordinator() -> Coordinator { Coordinator(search: search, close: close) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var answered = 0
        private let search: TerminalSearch
        private let close: () -> Void

        init(search: TerminalSearch, close: @escaping () -> Void) {
            self.search = search
            self.close = close
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { search.change(to: field.stringValue) }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline):
                NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? search.previous() : search.next()
            case #selector(NSResponder.cancelOperation):
                close()
            default:
                return false
            }
            return true
        }
    }
}
