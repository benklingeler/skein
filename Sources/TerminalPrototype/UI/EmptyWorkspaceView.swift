import SwiftUI

/// Shown while a workspace has no terminal. The mark gives way when the window is too low for it.
struct EmptyWorkspaceView: View {
    let newTerminal: () -> Void
    let openFile: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 28) {
                MarkShape()
                    .fill(Color.brandMuted)
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                actions
            }
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.brandText)
    }

    private var actions: some View {
        VStack(spacing: 2) {
            action("New Terminal", "⌘T", newTerminal)
            action("Open File…", "⌘O", openFile)
        }
        .frame(width: 220)
    }

    private func action(_ title: String, _ shortcut: String, _ run: @escaping () -> Void) -> some View {
        HoverRow(action: run) {
            Text(title)
            Spacer()
            Text(shortcut).foregroundStyle(Color.brandMuted)
        }
        .font(.system(size: 13))
    }
}
