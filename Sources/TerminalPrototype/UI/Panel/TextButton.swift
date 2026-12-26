import SwiftUI

/// Words to click. The main button of a group stands out by its fill, not by another color.
struct TextButton: View {
    enum Size {
        /// Fits into a line of text.
        case small
        case regular

        var height: CGFloat { self == .small ? 20 : 26 }
        var padding: CGFloat { self == .small ? 7 : 11 }
    }

    let title: String
    var symbol: String?
    var help = ""
    var isMain = false
    var size = Size.regular
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .medium)) }
                Text(title)
            }
            .font(.system(size: 12, weight: size == .small ? .regular : .medium))
            .foregroundStyle(standsOut ? Color.brandSelection : .brandText)
            .padding(.horizontal, size.padding)
            .frame(height: size.height)
            .background(fill, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
            .fades(with: isHovered)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .help(help)
    }

    /// One that does nothing yet has nothing to stand out for, and its words stay readable.
    private var standsOut: Bool { isMain && isEnabled }

    private var fill: Color {
        let isLit = isHovered && isEnabled
        return .brandText.opacity(standsOut ? (isLit ? 0.85 : 1) : (isLit ? 0.14 : 0.08))
    }
}
