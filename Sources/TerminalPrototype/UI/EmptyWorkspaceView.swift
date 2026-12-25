import SwiftUI

/// Shown while a workspace has no terminal.
struct EmptyWorkspaceView: View {
    let newTerminal: () -> Void
    let openFile: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            action("New Terminal", "⌘T", newTerminal)
            action("Open File…", "⌘O", openFile)
        }
        .frame(width: 220)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.brandText)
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
