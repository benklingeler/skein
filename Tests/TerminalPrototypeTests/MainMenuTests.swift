import AppKit
import Testing
@testable import TerminalPrototype

struct MainMenuTests {
    @Test func noShortcutIsUsedTwice() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let file = FileManager.default.temporaryDirectory.appending(path: "terminal-menu-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = WorkspaceStore(file: file) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        let menu = MainMenu.make(appName: "Skein", controller: MainWindowController(store: store))
        let shortcuts = menu.items.compactMap(\.submenu).flatMap(\.items).filter { !$0.keyEquivalent.isEmpty }
            .map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        #expect(shortcuts.count > 40)
        #expect(Set(shortcuts).count == shortcuts.count)
    }
}
