import SwiftUI

/// A symbol to click, with its area drawn under the pointer.
struct IconButton: View {
    static let side: CGFloat = 24

    let label: String
    let symbol: String
    /// Whether what it turns off is on.
    var isOn = false
    var side = Self.side
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(isOn ? Color.brandText : .brandMuted)
                .frame(width: side, height: side)
                .background(
                    Color.brandText.opacity((isOn ? 0.08 : 0) + (isHovered ? 0.08 : 0)), in: .rect(cornerRadius: 6)
                )
                .contentShape(.rect)
                .fades(with: isHovered)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
