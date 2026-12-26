import AppKit
import Testing
@testable import TerminalPrototype

@Suite(.serialized)
struct MainMenuTests {
    private func makeMenu() throws -> [NSMenu] {
        NSApplication.shared.setActivationPolicy(.accessory)
        let file = FileManager.default.temporaryDirectory.appending(path: "terminal-menu-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = WorkspaceStore(file: file) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        let controller = MainWindowController(store: store)
        return MainMenu.make(appName: "Skein", controller: controller).items.compactMap(\.submenu)
    }

    @Test func noShortcutIsUsedTwice() throws {
        let shortcuts = try makeMenu().flatMap(\.items).filter { !$0.keyEquivalent.isEmpty }
            .map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        #expect(shortcuts.count > 40)
        #expect(Set(shortcuts).count == shortcuts.count)
    }

    @Test func aFieldCanTakeTypingBack() throws {
        let edit = try #require(makeMenu().first { $0.title == "Edit" })
        #expect(edit.items.prefix(2).map { $0.action?.description } == ["undo:", "redo:"])
        #expect(edit.items.prefix(2).allSatisfy { $0.target == nil })
    }

    @Test func macOSKnowsTheMenusItAddsTo() throws {
        let menus = try makeMenu()
        #expect(menus.map(\.title) == ["Skein", "Shell", "Edit", "Command", "Git", "View", "Go", "Window", "Help"])
        #expect(NSApp.windowsMenu === menus[7])
        #expect(NSApp.helpMenu === menus[8])
        #expect(NSApp.servicesMenu != nil)
    }

    @Test func helpLeadsToWebPages() throws {
        let entries = try #require(try makeMenu().last).items.filter { $0.action == #selector(AppDelegate.openPage) }
        #expect(entries.count == 3)
        #expect(entries.allSatisfy { ($0.representedObject as? URL)?.scheme == "https" })
    }
}
