import AppKit

/// Terminal background colors, shared by the engine theme and the pane cards.
enum Palette {
    static let lightBackground = "FFFFFF"
    static let darkBackground = "16181B"

    static let paneBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(hex: darkBackground)
            : NSColor(hex: lightBackground)
    }
}

private extension NSColor {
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
