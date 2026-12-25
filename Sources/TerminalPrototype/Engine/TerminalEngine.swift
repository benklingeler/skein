import GhosttyTerminal

/// The Ghostty instance behind terminals. Only the Engine folder knows about the Ghostty package.
final class TerminalEngine {
    /// The one of the app.
    static let shared = TerminalEngine()

    let controller = TerminalController(
        configuration: TerminalEngine.fixed,
        theme: TerminalTheme(light: TerminalColors.light.configuration, dark: TerminalColors.dark.configuration)
    )

    init() { controller.setTerminalConfiguration(Self.configuration(for: AppSettings())) }

    /// Changes all its terminals at once. Only the size of the scrollback waits for new ones.
    func apply(_ settings: AppSettings) {
        controller.setTheme(TerminalTheme(
            light: TerminalColors.light(settings).configuration, dark: TerminalColors.dark(settings).configuration
        ))
        controller.setTerminalConfiguration(Self.configuration(for: settings))
    }

    /// What no setting changes.
    private static let fixed = TerminalConfiguration { config in
        // Ghostty's default shortcuts would swallow the app's own menu shortcuts.
        config.withCustom("keybind", "clear")
        for binding in lineEditing { config.withCustom("keybind", binding) }
        config.withWindowPaddingX(12)
        config.withWindowPaddingY(10)
        config.withCustom("window-padding-balance", "true")
        // The cursor has the shape from the settings at the prompt too.
        config.withCustom("shell-integration-features", "no-cursor")
    }

    /// The Mac's keys for moving by word and line, as Ghostty has them. Shells know only the characters they send.
    private static let lineEditing = [
        "alt+arrow_left=esc:b", "alt+arrow_right=esc:f",
        "super+arrow_left=text:\\x01", "super+arrow_right=text:\\x05", "super+backspace=text:\\x15",
    ]

    private static func configuration(for settings: AppSettings) -> TerminalConfiguration {
        TerminalConfiguration { config in
            if let family = settings.fontFamily { config.withFontFamily(family) }
            config.withFontSize(Float(settings.fontSize))
            config.withCursorStyle(settings.cursorShape.style)
            config.withCursorStyleBlink(settings.cursorBlinks)
            config.withCustom("scrollback-limit", "\(settings.scrollbackMegabytes * 1_000_000)")
            config.withCustom("copy-on-select", settings.copiesOnSelect ? "clipboard" : "false")
            config.withCustom("macos-option-as-alt", settings.optionKey.value)
        }
    }
}

private extension AppSettings.CursorShape {
    var style: TerminalCursorStyle {
        switch self {
        case .block: .block
        case .bar: .bar
        case .underline: .underline
        }
    }
}

private extension AppSettings.OptionKey {
    var value: String {
        switch self {
        case .characters: "false"
        case .left: "left"
        case .right: "right"
        case .both: "true"
        }
    }
}
