import AppKit
import SwiftUI

/// The colors of the brand, see BRAND.md. The engine theme takes the terminal background from here too.
enum Palette {
    static let lightBackground = "FFFFFF"
    static let darkBackground = "14171A"

    /// The window around the terminals.
    static let frame = color(light: "ECEFF1", dark: "1F2327")
    static let line = color(light: "D9DEE2", dark: "2E343A")
    static let selection = color(light: "FFFFFF", dark: "2E343A")
    /// The chosen row of a menu or list that has the color of a selection itself.
    static let highlight = color(light: "E3E8EC", dark: "424A52")
    static let text = color(light: "1B1F22", dark: "E6E9EB")
    static let mutedText = color(light: "5C666E", dark: "9BA3AA")
    /// Only for what needs the user.
    static let coral = color(light: "C4341D", dark: "FF6A52")
    /// Only for the lines of a diff: the green and red of our terminal theme.
    static let added = color(light: "1F7A4D", dark: "6CC495")
    static let removed = color(light: "C4341D", dark: "FF7A66")

    /// What stands behind the text of a terminal with the themes from the settings.
    static func paneBackground(_ settings: AppSettings) -> NSColor {
        color(light: TerminalColors.light(settings).background, dark: TerminalColors.dark(settings).background)
    }

    private static func color(light: String, dark: String) -> NSColor {
        NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }
}

extension Color {
    static let brandFrame = Color(nsColor: Palette.frame)
    static let brandLine = Color(nsColor: Palette.line)
    static let brandSelection = Color(nsColor: Palette.selection)
    static let brandHighlight = Color(nsColor: Palette.highlight)
    static let brandText = Color(nsColor: Palette.text)
    static let brandMuted = Color(nsColor: Palette.mutedText)
    static let brandCoral = Color(nsColor: Palette.coral)
    static let brandAdded = Color(nsColor: Palette.added)
    static let brandRemoved = Color(nsColor: Palette.removed)
}

extension NSColor {
    /// Six hex digits without a sign in front.
    convenience init(hex: String) {
        let value = Int(hex, radix: 16) ?? 0
        self.init(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255,
            green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}
