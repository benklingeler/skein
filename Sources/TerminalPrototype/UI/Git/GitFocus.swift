import Foundation
import Observation

/// The repository around the terminal that has the keyboard in one window.
@Observable
final class GitFocus {
    /// Nil if the folder of the terminal belongs to none.
    private(set) var repository: GitRepository?
    private(set) var folder = ""
    /// False until the first folder was looked at.
    private(set) var isKnown = false

    /// Whether the window is on the screen. A repository that nobody sees is not watched.
    @ObservationIgnored var isVisible = false { didSet { if isVisible != oldValue { watch() } } }
    /// Whether the panel is open, which shows the repository also without the bar.
    @ObservationIgnored var isPanelOpen = false { didSet { if isPanelOpen != oldValue { watch() } } }
    /// Called when another terminal gets the keyboard, or when the open panel shows another repository than the bar.
    @ObservationIgnored var onMove: () -> Void = {}

    @ObservationIgnored let store: WorkspaceStore
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var pane: Pane.ID?

    init(store: WorkspaceStore) {
        self.store = store
        follow()
    }

    var git: GitService { store.services.git }

    var canBeRepository: Bool { GitFolder.canBeCreated(in: folder) }

    /// The folder changes with the terminal and with each "cd". Any command can make a repository or take one away.
    private func follow() {
        let (pane, place, _, _) = withObservationTracking {
            let pane = store.active.focusedPane
            return (
                pane?.id, pane?.directory ?? store.active.folder, pane?.shell.last?.record.date,
                store.services.settings.showsStatusBar
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        if pane != self.pane {
            self.pane = pane
            onMove()
        }
        if place != folder { folder = place }
        look()
    }

    func look() {
        let folder = folder
        search?.cancel()
        search = Task {
            let found = await git.repository(around: folder)
            guard !Task.isCancelled else { return }
            if repository !== found {
                repository = found
                // A "cd" led to another one, and the panel would go on with the one before.
                if isPanelOpen { onMove() }
            }
            if !isKnown { isKnown = true }
            watch()
            // Without the bar nobody watches it, but the menu still says what comes next.
            if isVisible, !isSeen { found?.refreshSoon() }
        }
    }

    /// The user comes back, maybe from the browser, where a request was merged.
    func windowBecameKey() {
        // Maybe it was installed in the meantime.
        if git.program == nil { git.findProgram() }
        guard isVisible, let repository else { return }
        if isSeen { git.look(at: repository) } else { repository.refreshSoon() }
    }

    private var isSeen: Bool { isVisible && (isPanelOpen || store.services.settings.showsStatusBar) }

    private func watch() { git.show(isSeen ? repository : nil, in: self) }
}
