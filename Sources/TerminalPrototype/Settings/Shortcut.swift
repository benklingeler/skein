import AppKit

/// Keys that belong to a menu command.
struct Shortcut: Equatable {
    /// As menus have it: a letter is lowercase, and Shift is part of any other character.
    let key: String
    let modifiers: NSEvent.ModifierFlags

    init(key: String, modifiers: NSEvent.ModifierFlags) {
        self.key = key
        self.modifiers = modifiers.intersection([.control, .option, .shift, .command])
    }

    /// Nil for an item without a shortcut.
    init?(of item: NSMenuItem) {
        guard !item.keyEquivalent.isEmpty else { return nil }
        self.init(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
    }

    /// Nil for keys that the terminal needs itself. Only Command and Control with a key that types nothing are free.
    init?(pressed event: NSEvent) {
        guard let key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return nil }
        var modifiers = event.modifierFlags
        let typesNothing = Self.typesNothing(key)
        guard modifiers.contains(.command) || (modifiers.contains(.control) && typesNothing) else { return nil }
        if !typesNothing, key == key.uppercased() { modifiers.remove(.shift) }
        self.init(key: key, modifiers: modifiers)
    }

    /// Arrows, function keys and the like.
    static func typesNothing(_ key: String) -> Bool { names[key] != nil }

    // MARK: - As the settings keep it

    private static let words: [(String, NSEvent.ModifierFlags, String)] = [
        ("control+", .control, "⌃"), ("option+", .option, "⌥"), ("shift+", .shift, "⇧"), ("command+", .command, "⌘"),
    ]

    /// Such as "shift+command+d".
    init?(_ text: String) {
        var rest = Substring(text)
        var modifiers: NSEvent.ModifierFlags = []
        for (word, flag, _) in Self.words where rest.hasPrefix(word) {
            rest = rest.dropFirst(word.count)
            modifiers.insert(flag)
        }
        guard !rest.isEmpty else { return nil }
        self.init(key: String(rest), modifiers: modifiers)
    }

    var text: String {
        Self.words.filter { modifiers.contains($0.1) }.map(\.0).joined() + key
    }

    // MARK: - As people read it

    var symbols: String {
        Self.words.filter { modifiers.contains($0.1) }.map(\.2).joined() + (Self.names[key] ?? key.uppercased())
    }

    private static let names: [String: String] = {
        var names = ["\t": "⇥", "\u{19}": "⇥", "\r": "↩", " ": "Space", "\u{7F}": "⌫", "\u{1B}": "⎋"]
        let keys: [(Int, String)] = [
            (NSUpArrowFunctionKey, "↑"), (NSDownArrowFunctionKey, "↓"), (NSLeftArrowFunctionKey, "←"),
            (NSRightArrowFunctionKey, "→"), (NSPageUpFunctionKey, "⇞"), (NSPageDownFunctionKey, "⇟"),
            (NSHomeFunctionKey, "↖"), (NSEndFunctionKey, "↘"), (NSDeleteFunctionKey, "⌦"),
        ] + (1 ... 20).map { (NSF1FunctionKey + $0 - 1, "F\($0)") }
        for (key, name) in keys {
            if let character = UnicodeScalar(key) { names[String(Character(character))] = name }
        }
        return names
    }()
}

/// The shortcuts of the menus: what the app chose, and what the user made of it.
final class MenuShortcuts {
    struct Command: Identifiable {
        let id: String
        let title: String
        let menu: String
        let standard: Shortcut?
    }

    /// What the user can change. Copy, Quit and the like stay as they are on every Mac.
    let commands: [Command]
    private let items: [String: NSMenuItem]
    private let menu: NSMenu
    private let settings: AppSettings

    init(menu: NSMenu, settings: AppSettings) {
        self.menu = menu
        self.settings = settings
        var commands: [Command] = []
        var items: [String: NSMenuItem] = [:]
        for submenu in menu.items.compactMap(\.submenu) {
            // The numbered commands count the terminals and workspaces, so each number keeps its key.
            for item in submenu.items where item.target is MainWindowController && item.tag == 0 {
                guard let action = item.action, !Self.numbered.contains(action) else { continue }
                let id = NSStringFromSelector(action).replacing(":", with: "")
                commands.append(Command(id: id, title: item.title, menu: submenu.title, standard: Shortcut(of: item)))
                items[id] = item
            }
        }
        self.commands = commands
        self.items = items
    }

    private static let numbered = [
        #selector(MainWindowController.openPane), #selector(MainWindowController.openWorkspace),
    ]

    /// A new version can bring a command with keys that the user has given to another one. Then it gets none.
    func shortcut(of command: Command) -> Shortcut? {
        if let chosen = settings.shortcuts[command.id] { return Shortcut(chosen) }
        guard let standard = command.standard else { return nil }
        return settings.shortcuts.values.contains(standard.text) ? nil : standard
    }

    func isChanged(_ command: Command) -> Bool { settings.shortcuts[command.id] != nil }

    func apply() {
        for command in commands {
            let shortcut = shortcut(of: command)
            items[command.id]?.keyEquivalent = shortcut?.key ?? ""
            items[command.id]?.keyEquivalentModifierMask = shortcut?.modifiers ?? []
        }
    }

    /// Gives a command another shortcut, or none. Returns the title of the command that has it already, and changes
    /// nothing then.
    @discardableResult
    func change(_ command: Command, to shortcut: Shortcut?) -> String? {
        if let shortcut, let owner = owner(of: shortcut, besides: command) { return owner }
        settings.shortcuts[command.id] = shortcut == command.standard ? nil : shortcut?.text ?? ""
        return nil
    }

    func resetAll() { settings.shortcuts = [:] }

    private func owner(of shortcut: Shortcut, besides command: Command) -> String? {
        if let other = commands.first(where: { $0.id != command.id && self.shortcut(of: $0) == shortcut }) {
            return other.title
        }
        let ours = Set(items.values.map(ObjectIdentifier.init))
        return menu.items.compactMap(\.submenu).flatMap(\.items)
            .first { !ours.contains(ObjectIdentifier($0)) && Shortcut(of: $0) == shortcut }?.title
    }
}
