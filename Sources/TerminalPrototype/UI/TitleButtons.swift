import AppKit
import SwiftUI

/// The buttons at the right end of the title bar. Drawn by the app, because the system puts toolbar buttons closer
/// to the edge of the window than the terminals below them.
struct TitleButtons: View {
    private static let spacing: CGFloat = 2
    /// Three buttons and the distance to the edge of the window.
    static let width = 3 * IconButton.side + 2 * spacing + PaneAreaView.gap

    let splitRight: () -> Void
    let splitDown: () -> Void
    let newTab: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        HStack(spacing: Self.spacing) {
            IconButton(label: "Split Right", symbol: "square.split.2x1", action: splitRight)
            IconButton(label: "Split Down", symbol: "square.split.1x2", action: splitDown)
            IconButton(label: "New Tab", symbol: "plus", action: newTab)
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
        hosting.frame.size = NSSize(width: Self.width, height: IconButton.side)
        let controller = NSTitlebarAccessoryViewController()
        controller.layoutAttribute = .trailing
        controller.view = hosting
        return controller
    }
}
