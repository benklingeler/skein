import GhosttyTerminal

/// Shared Ghostty instance. Only the Engine folder knows about the Ghostty package.
enum TerminalEngine {
    static let controller = TerminalController(
        configuration: TerminalConfiguration { config in
            // Ghostty's default shortcuts would swallow the app's own menu shortcuts.
            config.withCustom("keybind", "clear")
            config.withFontSize(13)
            config.withCursorStyle(.block)
            config.withCursorStyleBlink(false)
            config.withWindowPaddingX(12)
            config.withWindowPaddingY(10)
            config.withCustom("window-padding-balance", "true")
            config.withCustom("scrollback-limit", "10000000")
        },
        theme: TerminalTheme(light: light, dark: dark)
    )

    private static let light = theme(
        background: Palette.lightBackground, foreground: "1F2328", cursor: "1F2328", selection: "CFD6DE",
        colors: [
            "#24292F", "#CF222E", "#116329", "#7D4E00", "#0969DA", "#8250DF", "#1B7C83", "#6E7781",
            "#57606A", "#A40E26", "#1A7F37", "#633C01", "#218BFF", "#A475F9", "#3192AA", "#8C959F",
        ]
    )

    private static let dark = theme(
        background: Palette.darkBackground, foreground: "E3E5E8", cursor: "E3E5E8", selection: "3A4048",
        colors: [
            "#484F58", "#FF7B72", "#3FB950", "#D29922", "#58A6FF", "#BC8CFF", "#39C5CF", "#B1BAC4",
            "#6E7681", "#FFA198", "#56D364", "#E3B341", "#79C0FF", "#D2A8FF", "#56D4DD", "#FFFFFF",
        ]
    )

    private static func theme(
        background: String, foreground: String, cursor: String, selection: String, colors: [String]
    ) -> TerminalConfiguration {
        TerminalConfiguration { config in
            config.withBackground(background)
            config.withForeground(foreground)
            config.withCursorColor(cursor)
            config.withSelectionBackground(selection)
            for (index, color) in colors.enumerated() {
                config.withPalette(index, color: color)
            }
        }
    }
}
