import AppKit
import SwiftUI

/// The buttons at the right end of the title bar. Drawn by the app, because the system puts toolbar buttons closer
/// to the edge of the window than the terminals below them.
struct TitleButtons: View {
    private static let side: CGFloat = 24
    private static let spacing: CGFloat = 2
    /// Three buttons and the distance to the edge of the window.
    static let width = 3 * side + 2 * spacing + PaneAreaView.gap

    let splitRight: () -> Void
    let splitDown: () -> Void
    let newTab: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        HStack(spacing: Self.spacing) {
            TitleButton(label: "Split Right", symbol: "square.split.2x1", side: Self.side, action: splitRight)
            TitleButton(label: "Split Down", symbol: "square.split.1x2", side: Self.side, action: splitDown)
            TitleButton(label: "New Tab", symbol: "plus", side: Self.side, action: newTab)
        }
        .opacity(appearsActive ? 1 : 0.5)
        .padding(.trailing, PaneAreaView.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    /// At the end of the title bar, over its whole height.
    func accessory() -> NSTitlebarAccessoryViewController {
        let hosting = NSHostingView(rootView: self)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame.size = NSSize(width: Self.width, height: Self.side)
        let controller = NSTitlebarAccessoryViewController()
        controller.layoutAttribute = .trailing
        controller.view = hosting
        return controller
    }
}

private struct TitleButton: View {
    let label: String
    let symbol: String
    let side: CGFloat
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(Color.brandMuted)
                .frame(width: side, height: side)
                .background(Color.brandText.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
