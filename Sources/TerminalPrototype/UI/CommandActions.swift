import AppKit

/// What the Command menu does, always in the terminal that has the keyboard.
extension MainWindowController {
    private var shell: PaneShell? { store.active.focusedPane?.shell }

    @objc func writeCommand(_: Any?) { shell?.startQuestion() }
    @objc func fixLastCommand(_: Any?) { shell?.fixLast() }

    /// Nil for items that are not in this menu.
    func canPerformCommand(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(writeCommand):
            return shell?.canAsk == true
        case #selector(fixLastCommand):
            return shell?.canFix == true
        default:
            return nil
        }
    }
}
