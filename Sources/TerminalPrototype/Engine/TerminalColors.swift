import GhosttyTerminal
import GhosttyTheme

/// The colors of a terminal, as hex digits without a sign in front.
struct TerminalColors: Equatable, Identifiable {
    let name: String
    let isDark: Bool
    let background: String
    let foreground: String
    /// The 16 colors that programs know by number.
    let palette: [String]
    fileprivate let cursor: String?
    fileprivate let cursorText: String?
    fileprivate let selection: String?
    fileprivate let selectedText: String?

    var id: String { name }

    /// The themes that come with Ghostty, by name.
    static let all: [TerminalColors] = GhosttyThemeCatalog.allThemes
        .map { TerminalColors($0) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    /// The colors that the settings choose. A theme that a later version of Ghostty dropped falls back to ours.
    static func light(_ settings: AppSettings) -> TerminalColors { named(settings.lightTheme) ?? .light }
    static func dark(_ settings: AppSettings) -> TerminalColors { named(settings.darkTheme) ?? .dark }

    private static func named(_ name: String?) -> TerminalColors? {
        name.flatMap { name in all.first { $0.name == name } }
    }

    static let light = TerminalColors(
        name: "Skein", isDark: false, background: Palette.lightBackground, foreground: "1B1F22",
        palette: [
            "1B1F22", "C4341D", "1F7A4D", "8A5A00", "1A66C2", "7C4BC4", "14757D", "66717A",
            "566068", "A82A16", "17653F", "704900", "14529E", "643AA3", "0F5F66", "8A949C",
        ],
        cursor: "1B1F22", cursorText: nil, selection: "D3DAE0", selectedText: nil
    )

    static let dark = TerminalColors(
        name: "Skein", isDark: true, background: Palette.darkBackground, foreground: "E6E9EB",
        palette: [
            "4A525A", "FF7A66", "6CC495", "E0B25C", "6FB1F5", "C29BEF", "5CC4CC", "BCC5CB",
            "7C868E", "FF9C8C", "8FDBB0", "F0CB84", "98C9FA", "D7B9F7", "86DADF", "FFFFFF",
        ],
        cursor: "E6E9EB", cursorText: nil, selection: "3A424A", selectedText: nil
    )

    var configuration: TerminalConfiguration {
        TerminalConfiguration { config in
            config.withBackground(background)
            config.withForeground(foreground)
            if let cursor { config.withCursorColor(cursor) }
            if let cursorText { config.withCursorText(cursorText) }
            if let selection {
                config.withSelectionBackground(selection)
                // Ghostty would take the color of the background, which nobody can read on most selections.
                config.withSelectionForeground(selectedText ?? foreground)
            } else if let selectedText {
                config.withSelectionForeground(selectedText)
            }
            for (index, color) in palette.enumerated() { config.withPalette(index, color: "#" + color) }
        }
    }
}

private extension TerminalColors {
    init(_ theme: GhosttyThemeDefinition) {
        self.init(
            name: theme.name, isDark: theme.isDark, background: theme.background, foreground: theme.foreground,
            palette: (0 ..< 16).map { theme.palette[$0] ?? theme.foreground },
            cursor: theme.cursorColor, cursorText: theme.cursorText, selection: theme.selectionBackground,
            selectedText: theme.selectionForeground
        )
    }
}
