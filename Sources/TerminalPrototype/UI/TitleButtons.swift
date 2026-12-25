import AppKit
import SwiftUI

/// The buttons at the right end of the title bar. Drawn by the app, because the system puts toolbar buttons closer
/// to the edge of the window than the terminals below them.
struct TitleButtons: View {
    struct Actions {
        let splitRight: () -> Void
        let splitDown: () -> Void
        let newTab: () -> Void
        let zoom: () -> Void
        let typeInAll: () -> Void
    }

    private static let spacing: CGFloat = 2
    /// Room for all of them and the distance to the edge of the window.
    static let width = width(of: 5)

    /// The first two show only while they end something.
    static func width(for tab: Workspace.Tab?) -> CGFloat {
        width(of: 3 + (tab?.typesInAll == true ? 1 : 0) + (tab?.isZoomed == true ? 1 : 0))
    }

    private static func width(of count: Int) -> CGFloat {
        CGFloat(count) * IconButton.side + CGFloat(count - 1) * spacing + PaneAreaView.gap
    }

    let store: WorkspaceStore
    let actions: Actions
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let tab = store.active.selectedTab
        HStack(spacing: Self.spacing) {
            if tab?.typesInAll == true {
                IconButton(label: "Stop Typing in All Splits", symbol: "keyboard", isOn: true, action: actions.typeInAll)
                    .transition(.opacity)
            }
            if tab?.isZoomed == true {
                IconButton(
                    label: "Show All Splits", symbol: "arrow.down.right.and.arrow.up.left", isOn: true,
                    action: actions.zoom
                )
                .transition(.opacity)
            }
            IconButton(label: "Split Right", symbol: "square.split.2x1", action: actions.splitRight)
            IconButton(label: "Split Down", symbol: "square.split.1x2", action: actions.splitDown)
            IconButton(label: "New Tab", symbol: "plus", action: actions.newTab)
        }
        .fades(with: [tab?.typesInAll, tab?.isZoomed])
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
