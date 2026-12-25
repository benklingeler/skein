import AppKit
import Foundation
import SwiftUI
import Testing
@testable import TerminalPrototype

struct ShortcutTests {
    @Test(arguments: [
        ("command+d", "⌘D"), ("shift+command+d", "⇧⌘D"), ("control+option+shift+command+f", "⌃⌥⇧⌘F"),
        ("command++", "⌘+"), ("control+\t", "⌃⇥"), ("option+command+\u{F702}", "⌥⌘←"), ("command+\u{F704}", "⌘F1"),
    ])
    func theTextSurvivesTheSettings(text: String, symbols: String) throws {
        let shortcut = try #require(Shortcut(text))
        #expect(shortcut.text == text)
        #expect(shortcut.symbols == symbols)
    }

    private func pressed(_ key: String, _ modifiers: NSEvent.ModifierFlags) throws -> Shortcut? {
        Shortcut(pressed: try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
        )))
    }

    @Test func onlyKeysThatTheTerminalDoesNotNeedAreTaken() throws {
        #expect(try pressed("D", [.command, .shift])?.text == "shift+command+d")
        #expect(try pressed("/", [.command, .shift])?.text == "command+/", "Shift belongs to the character")
        #expect(try pressed("\t", .control)?.text == "control+\t")
        #expect(try pressed("\u{F702}", [.command, .numericPad, .function])?.text == "command+\u{F702}")
        #expect(try pressed("c", .control) == nil)
        #expect(try pressed("a", []) == nil)
        #expect(try pressed("b", .option) == nil)
        #expect(Shortcut("") == nil)
        #expect(Shortcut("command+") == nil)
    }
}

@Suite(.serialized)
struct MenuShortcutsTests {
    private func make(_ settings: AppSettings) -> (menu: NSMenu, shortcuts: MenuShortcuts, controller: MainWindowController) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let file = FileManager.default.temporaryDirectory.appending(path: "terminal-keys-\(UUID().uuidString).json")
        let store = WorkspaceStore(file: file) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        let controller = MainWindowController(store: store)
        let menu = MainMenu.make(appName: "Skein", controller: controller)
        return (menu, MenuShortcuts(menu: menu, settings: settings), controller)
    }

    private func item(_ title: String, in menu: NSMenu) throws -> NSMenuItem {
        try #require(menu.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == title })
    }

    @Test func aChangedShortcutReachesTheMenuAndTheNextStart() throws {
        let name = "terminal-shortcuts-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let (menu, shortcuts, controller) = make(AppSettings(defaults: defaults))
        let split = try #require(shortcuts.commands.first { $0.title == "Split Right" })
        let shortcut = Shortcut(key: "j", modifiers: .command)
        #expect(shortcuts.change(split, to: shortcut) == nil)
        shortcuts.apply()
        #expect(try Shortcut(of: item("Split Right", in: menu)) == shortcut)

        let (restarted, again, other) = make(AppSettings(defaults: defaults))
        again.apply()
        #expect(try Shortcut(of: item("Split Right", in: restarted)) == shortcut)
        again.resetAll()
        again.apply()
        #expect(try Shortcut(of: item("Split Right", in: restarted)) == split.standard)
        withExtendedLifetime((controller, other)) {}
    }

    @Test func aNewCommandLeavesTheKeysToTheOneThatTheUserChose() throws {
        let settings = AppSettings()
        // From a version in which these keys were free.
        settings.shortcuts = ["splitRight": "command+e"]
        let (menu, shortcuts, controller) = make(settings)
        shortcuts.apply()
        #expect(try item("Split Right", in: menu).keyEquivalent == "e")
        #expect(try item("Use Selection for Find", in: menu).keyEquivalent == "")
        withExtendedLifetime(controller) {}
    }

    @Test func aShortcutHasOneOwner() throws {
        let settings = AppSettings()
        let (menu, shortcuts, controller) = make(settings)
        let right = try #require(shortcuts.commands.first { $0.title == "Split Right" })
        let down = try #require(shortcuts.commands.first { $0.title == "Split Down" })
        #expect(shortcuts.change(down, to: right.standard) == "Split Right")
        #expect(shortcuts.change(down, to: Shortcut(key: "c", modifiers: .command)) == "Copy")
        #expect(settings.shortcuts.isEmpty)

        // Once it is free, another command can have it, and the first one cannot take it back.
        #expect(shortcuts.change(right, to: nil) == nil)
        #expect(shortcuts.change(down, to: right.standard) == nil)
        #expect(shortcuts.change(right, to: right.standard) == "Split Down")
        shortcuts.apply()
        #expect(try item("Split Right", in: menu).keyEquivalent == "")
        #expect(try Shortcut(of: item("Split Down", in: menu)) == right.standard)
        withExtendedLifetime(controller) {}
    }
}

/// Terminals whose settings change get their own engine. The other tests share one.
@Suite(.serialized)
struct TerminalSettingsTests {
    @Test func everyThemeHasItsColors() {
        #expect(TerminalColors.all.count > 400)
        #expect(Set(TerminalColors.all.map(\.name)).count == TerminalColors.all.count)
        #expect(TerminalColors.all.allSatisfy { $0.palette.count == 16 })
        let colors = TerminalColors.all.flatMap { [$0.background, $0.foreground] + $0.palette }
        #expect(colors.allSatisfy { $0.count == 6 && Int($0, radix: 16) != nil })
    }

    @Test func selectedTextHasAColorOfItsOwn() {
        for colors in [TerminalColors.light, .dark] {
            #expect(colors.configuration.rendered.contains("selection-foreground = \(colors.foreground)"))
        }
        #expect(TerminalColors.all.allSatisfy { theme in
            let text = theme.configuration.rendered
            return !text.contains("selection-background") || text.contains("selection-foreground")
        })
    }

    @Test func aThemeThatIsGoneFallsBackToOurs() {
        let settings = AppSettings()
        settings.darkTheme = "Gone"
        #expect(TerminalColors.dark(settings) == .dark)
        settings.darkTheme = "Dracula"
        #expect(TerminalColors.dark(settings).name == "Dracula")
    }

    @Test func arrowsMoveThroughTheThemesThatWereFound() {
        let found = TerminalColors.search("dark GRUVBOX", in: TerminalColors.all)
        #expect(found.count > 1)
        #expect(found.allSatisfy { $0.name.contains("Gruvbox") && $0.name.contains("Dark") })
        #expect(TerminalColors.neighbor(of: "Skein", by: 1, in: found) == found[0].name)
        #expect(TerminalColors.neighbor(of: found[0].name, by: 1, in: found) == found[1].name)
        #expect(TerminalColors.neighbor(of: found[0].name, by: -1, in: found) == found[0].name)
        #expect(TerminalColors.neighbor(of: found[0].name, by: 1, in: []) == nil)
        #expect(TerminalColors.search("", in: found) == found)
    }

    @Test func aClickedRowIsTheNewTheme() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        final class Choice { var name = "Dracula" }
        let choice = Choice()
        let themes = TerminalColors.search("gruvbox dark", in: TerminalColors.all)
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 380), styleMask: [.titled], backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ThemeList(
            themes: themes, selection: Binding(get: { choice.name }, set: { choice.name = $0 })
        ))
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        func table(in view: NSView) -> NSTableView? {
            (view as? NSTableView) ?? view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        let list = try #require(window.contentView.flatMap { table(in: $0) })
        list.selectRowIndexes([1], byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(choice.name == themes[1].name)
    }

    @Test func aThemeAndASizeReachAnOpenTerminal() async throws {
        let engine = TerminalEngine()
        let harness = try await PaneHarness(engine: engine)
        defer { harness.close() }
        let columns = try await harness.output(of: "stty size")
        let settings = AppSettings()
        settings.lightTheme = "iTerm2 Solarized Light"
        settings.darkTheme = "iTerm2 Solarized Light"
        settings.fontSize = 26
        engine.apply(settings)
        try await Task.sleep(for: .seconds(1))
        let color = try #require(try harness.picture().colorAt(x: 0.9, y: 0.9)?.usingColorSpace(.sRGB))
        let expected = NSColor(hex: try #require(TerminalColors.all.first { $0.name == "iTerm2 Solarized Light" }).background)
        #expect(abs(color.redComponent - expected.redComponent) < 0.03)
        #expect(abs(color.blueComponent - expected.blueComponent) < 0.03)
        let smaller = try await harness.output(of: "stty size")
        let (before, after) = (columns.split(separator: " ").compactMap { Int($0) }, smaller.split(separator: " ").compactMap { Int($0) })
        #expect(try #require(after.last) < #require(before.last) * 2 / 3, "\(columns) became \(smaller)")
    }

    @Test func higherLinesLeaveRoomForFewer() async throws {
        let engine = TerminalEngine()
        let harness = try await PaneHarness(engine: engine)
        defer { harness.close() }
        let before = try await harness.grid()
        let settings = AppSettings()
        settings.lineHeight = 150
        engine.apply(settings)
        try await harness.wait { harness.pane.session.display.scroll.visible < before.rows }
        let after = try await harness.grid()
        #expect(after.columns == before.columns)
        #expect(abs(Double(before.rows) / Double(after.rows) - 1.5) < 0.1, "\(before.rows) became \(after.rows)")
    }

    @Test func theOptionKeyCanBeAlt() async throws {
        let engine = TerminalEngine()
        let harness = try await PaneHarness(engine: engine)
        defer { harness.close() }
        let settings = AppSettings()
        settings.optionKey = .both
        engine.apply(settings)
        // In zsh, Alt and a period insert the last word of the command before.
        harness.type("true lastword")
        harness.press(.return)
        try await harness.wait { harness.finishedCommands == 1 }
        harness.pressAlt("b", keyCode: 11)
        harness.type("echo ")
        harness.pressAlt(".", keyCode: 47)
        try await harness.wait { harness.pane.session.text.contains("echo lastword") }
    }
}
