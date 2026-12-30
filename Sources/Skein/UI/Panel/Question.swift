import AppKit

/// Asks before something that is hard to take back.
struct Question {
    let title: String
    var text = ""
    /// What the button says that goes on.
    let confirm: String
    var isDestructive = true
    let act: () -> Void

    func ask(in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: confirm).hasDestructiveAction = isDestructive
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { act() } }
    }
}
