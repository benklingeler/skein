import SwiftUI

/// A symbol to click, with its area drawn under the pointer.
struct IconButton: View {
    static let side: CGFloat = 24

    let label: String
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(Color.brandMuted)
                .frame(width: Self.side, height: Self.side)
                .background(Color.brandText.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 6))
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
