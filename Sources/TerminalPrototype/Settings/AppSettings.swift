import Foundation
import Observation

/// What the user can change in the settings window. Kept in the defaults of the app.
@Observable
final class AppSettings {
    enum Appearance: String, CaseIterable {
        case system, light, dark
    }

    enum CursorShape: String, CaseIterable {
        case block, bar, underline
    }

    /// Which Option keys send Alt to the terminal instead of typing characters such as @ or |.
    enum OptionKey: String, CaseIterable {
        case characters, left, right, both
    }

    /// The command line agent that writes commands from a question.
    enum Assistant: String, CaseIterable {
        case automatic, claude, gemini, codex, agy, ollama, off
    }

    /// How often the app looks for new commits on its own.
    enum FetchPause: String, CaseIterable {
        case short, normal, long, never

        var duration: TimeInterval? {
            switch self {
            case .short: 5 * 60
            case .normal: 15 * 60
            case .long: 60 * 60
            case .never: nil
            }
        }
    }

    /// What a pull does when both sides have new commits.
    enum PullStyle: String, CaseIterable {
        case rebase, merge
    }

    // MARK: Look

    var appearance: Appearance { didSet { save(appearance.rawValue, "appearance") } }
    /// Nil for JetBrains Mono, which Ghostty brings.
    var fontFamily: String? { didSet { save(fontFamily, "fontFamily") } }
    var fontSize: Int { didSet { save(fontSize, "fontSize") } }
    /// In percent of what the font asks for.
    var lineHeight: Int { didSet { save(lineHeight, "lineHeight") } }
    /// The name of a theme, nil for the one of Skein.
    var lightTheme: String? { didSet { save(lightTheme, "lightTheme") } }
    var darkTheme: String? { didSet { save(darkTheme, "darkTheme") } }
    /// Of the background of the terminals, in percent. The text always stays solid.
    var opacity: Int { didSet { save(opacity, "opacity") } }
    var cursorShape: CursorShape { didSet { save(cursorShape.rawValue, "cursorShape") } }
    var cursorBlinks: Bool { didSet { save(cursorBlinks, "cursorBlinks") } }

    // MARK: Terminal

    /// The path of the shell for new terminals. Nil for the login shell.
    var shell: String? { didSet { save(shell, "shell") } }
    var scrollbackMegabytes: Int { didSet { save(scrollbackMegabytes, "scrollbackMegabytes") } }
    var optionKey: OptionKey { didSet { save(optionKey.rawValue, "optionKey") } }
    var copiesOnSelect: Bool { didSet { save(copiesOnSelect, "copiesOnSelect") } }
    var restoresOutput: Bool { didSet { save(restoresOutput, "restoresOutput") } }
    var notifiesLongCommands: Bool { didSet { save(notifiesLongCommands, "notifiesLongCommands") } }
    /// Whether other apps are kept from reading the keyboard while this one is in front.
    var securesKeyboard: Bool { didSet { save(securesKeyboard, "securesKeyboard") } }
    /// Whether ssh tells other computers a terminal type that all of them know.
    var adaptsSSH: Bool { didSet { save(adaptsSSH, "adaptsSSH") } }

    // MARK: Commands

    /// Whether the command stays in view while its output is scrolled.
    var pinsCommand: Bool { didSet { save(pinsCommand, "pinsCommand") } }
    /// Whether Tab opens the menu of the app instead of the one of the shell.
    var completesOnTab: Bool { didSet { save(completesOnTab, "completesOnTab") } }
    var completesWhileTyping: Bool { didSet { save(completesWhileTyping, "completesWhileTyping") } }
    /// The rest of an earlier command, in gray behind the cursor.
    var suggestsFromHistory: Bool { didSet { save(suggestsFromHistory, "suggestsFromHistory") } }
    var keepsHistory: Bool { didSet { save(keepsHistory, "keepsHistory") } }
    var assistant: Assistant { didSet { save(assistant.rawValue, "assistant") } }

    // MARK: Git

    /// Whether the window has a bar at the bottom.
    var showsStatusBar: Bool { didSet { save(showsStatusBar, "showsStatusBar") } }
    var fetchPause: FetchPause { didSet { save(fetchPause.rawValue, "fetchPause") } }
    /// Counts where git has no setting of its own for it.
    var pullStyle: PullStyle { didSet { save(pullStyle.rawValue, "pullStyle") } }
    /// The folders with the repositories of the user. Empty for the ones with a usual name.
    var projectFolders: [String] { didSet { save(projectFolders, "projectFolders") } }

    /// Takes folders that are there already only once.
    func addProjectFolders(_ folders: [String]) {
        let known = projectFolders.map(\.onDisk)
        projectFolders += folders.filter { !known.contains($0.onDisk) }
    }

    // MARK: Shortcuts

    /// The keys that show and hide the app from every other one, as "Hotkey" writes them.
    var hotkey: String? { didSet { save(hotkey, "hotkey") } }
    /// Changed shortcuts by the name of the menu command. An empty text removes the shortcut.
    var shortcuts: [String: String] { didSet { save(shortcuts, "shortcuts") } }

    // MARK: Detail

    var detailLevel: DetailLevel { didSet { save(detailLevel.rawValue, "detailLevel") } }
    /// What differs from the level, by the name of the detail.
    var detailChanges: [String: Bool] { didSet { save(detailChanges, "detailChanges") } }
    /// Whether a new user still has to pick a level. Nil until the first start with this question.
    var asksForLevel: Bool? { didSet { save(asksForLevel, "asksForLevel") } }

    @ObservationIgnored private let defaults: UserDefaults?

    static let fontSizes = 8 ... 32
    static let lineHeights = 100 ... 160
    /// With less, text in gray is hard to read over a bright desktop.
    static let opacities = 60 ... 100

    /// Of the frame and of a terminal, from 0 to 1. The terminal lies on the frame, and together they have the
    /// opacity from the settings.
    var layerOpacity: Double { 1 - (1 - Double(opacity) / 100).squareRoot() }

    /// Without defaults, nothing is read or kept.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        func value<Value>(_ key: String, _ standard: Value) -> Value {
            defaults?.object(forKey: Self.prefix + key) as? Value ?? standard
        }
        func choice<Choice: RawRepresentable<String>>(_ key: String, _ standard: Choice) -> Choice {
            defaults?.string(forKey: Self.prefix + key).flatMap { Choice(rawValue: $0) } ?? standard
        }
        appearance = choice("appearance", .system)
        fontFamily = value("fontFamily", nil)
        fontSize = min(max(value("fontSize", 13), Self.fontSizes.lowerBound), Self.fontSizes.upperBound)
        lineHeight = min(max(value("lineHeight", 100), Self.lineHeights.lowerBound), Self.lineHeights.upperBound)
        lightTheme = value("lightTheme", nil)
        darkTheme = value("darkTheme", nil)
        opacity = min(max(value("opacity", 100), Self.opacities.lowerBound), Self.opacities.upperBound)
        cursorShape = choice("cursorShape", .bar)
        cursorBlinks = value("cursorBlinks", false)
        shell = value("shell", nil)
        scrollbackMegabytes = value("scrollbackMegabytes", 10)
        optionKey = choice("optionKey", .characters)
        copiesOnSelect = value("copiesOnSelect", false)
        restoresOutput = value("restoresOutput", true)
        notifiesLongCommands = value("notifiesLongCommands", true)
        securesKeyboard = value("securesKeyboard", false)
        adaptsSSH = value("adaptsSSH", true)
        pinsCommand = value("pinsCommand", true)
        completesOnTab = value("completesOnTab", true)
        completesWhileTyping = value("completesWhileTyping", true)
        suggestsFromHistory = value("suggestsFromHistory", true)
        keepsHistory = value("keepsHistory", true)
        assistant = choice("assistant", .automatic)
        showsStatusBar = value("showsStatusBar", true)
        fetchPause = choice("fetchPause", .normal)
        pullStyle = choice("pullStyle", .rebase)
        projectFolders = value("projectFolders", [])
        hotkey = value("hotkey", nil)
        shortcuts = value("shortcuts", [:])
        detailLevel = choice("detailLevel", .engineer)
        detailChanges = value("detailChanges", [:])
        asksForLevel = value("asksForLevel", nil)
    }

    private static let prefix = "setting."

    private func save(_ value: Any?, _ key: String) {
        if let value {
            defaults?.set(value, forKey: Self.prefix + key)
        } else {
            defaults?.removeObject(forKey: Self.prefix + key)
        }
    }

    /// What the shells read before each line, see Bundle/shell/skein.zsh.
    var shellScript: String {
        """
        _skein_menu=\(completesOnTab ? 1 : 0)
        _skein_typing=\(completesWhileTyping ? 1 : 0)
        _skein_ghost=\(suggestsFromHistory ? 1 : 0)
        _skein_ssh=\(adaptsSSH ? 1 : 0)
        _skein_questions=\(assistant == .off ? 0 : 1)

        """
    }
}
