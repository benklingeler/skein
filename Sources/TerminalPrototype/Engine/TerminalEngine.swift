import GhosttyTerminal

/// Shared Ghostty instance. Only the Engine folder knows about the Ghostty package.
enum TerminalEngine {
    static let controller = TerminalController(
        configuration: TerminalConfiguration { config in
            // Ghostty's default shortcuts would swallow the app's own menu shortcuts.
            config.withCustom("keybind", "clear")
            for binding in lineEditing { config.withCustom("keybind", binding) }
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

    /// The Mac's keys for moving by word and line, as Ghostty has them. Shells know only the characters they send.
    private static let lineEditing = [
        "alt+arrow_left=esc:b", "alt+arrow_right=esc:f",
        "super+arrow_left=text:\\x01", "super+arrow_right=text:\\x05", "super+backspace=text:\\x15",
    ]

    private static let light = theme(
        background: Palette.lightBackground, foreground: "1B1F22", cursor: "1B1F22", selection: "D3DAE0",
        colors: [
            "#1B1F22", "#C4341D", "#1F7A4D", "#8A5A00", "#1A66C2", "#7C4BC4", "#14757D", "#66717A",
            "#566068", "#A82A16", "#17653F", "#704900", "#14529E", "#643AA3", "#0F5F66", "#8A949C",
        ]
    )

    private static let dark = theme(
        background: Palette.darkBackground, foreground: "E6E9EB", cursor: "E6E9EB", selection: "3A424A",
        colors: [
            "#4A525A", "#FF7A66", "#6CC495", "#E0B25C", "#6FB1F5", "#C29BEF", "#5CC4CC", "#BCC5CB",
            "#7C868E", "#FF9C8C", "#8FDBB0", "#F0CB84", "#98C9FA", "#D7B9F7", "#86DADF", "#FFFFFF",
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
