import SwiftUI

/// What the focused terminal is doing and where. Drawn by the app, because the system title
/// does not line up with the terminals when the sidebar changes its width.
struct TitleView: View {
    let store: WorkspaceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(store.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.brandText)
            if let place {
                Text(place)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.brandMuted)
                    .truncationMode(.middle)
            }
        }
        .lineLimit(1)
        .contentTransition(.opacity)
        // Not with the text: a program may change its title all the time.
        .fades(with: store.active.focusedPaneID)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }

    private var place: String? {
        guard let pane = store.active.focusedPane else { return nil }
        return pane.isNamedAfterFolder || !pane.settings.shows(.folderPaths)
            ? store.active.name
            : "\(store.active.name), \(pane.directory.abbreviatingHome)"
    }
}

extension WorkspaceStore {
    var title: String { active.focusedPane?.displayTitle ?? active.name }
}
