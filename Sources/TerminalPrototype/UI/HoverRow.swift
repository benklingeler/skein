import SwiftUI

/// A row whose whole area is clickable.
struct HoverRow<Content: View>: View {
    var isSelected = false
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HoverRowLabel(isSelected: isSelected, isHovered: isHovered) { content }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The same row with a menu that opens on a click.
struct HoverMenuRow<Items: View, Content: View>: View {
    var verticalPadding: CGFloat = 6
    @ViewBuilder let items: Items
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        Menu { items } label: {
            HoverRowLabel(isSelected: false, isHovered: isHovered, verticalPadding: verticalPadding) { content }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
    }
}

private struct HoverRowLabel<Content: View>: View {
    let isSelected: Bool
    let isHovered: Bool
    var verticalPadding: CGFloat = 6
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.horizontal, 8)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
            .fades(with: background)
    }

    private var background: Color {
        isSelected ? .brandSelection : isHovered ? .brandText.opacity(0.06) : .clear
    }
}
