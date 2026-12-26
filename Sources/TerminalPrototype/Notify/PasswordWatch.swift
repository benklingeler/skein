import Foundation

/// Finds the terminals where a program asks for a password while the user looks at something else. Nothing tells when
/// that happens, so it looks once a second.
final class PasswordWatch {
    private let stores: () -> [WorkspaceStore]
    private var timer: Timer?

    init(stores: @escaping () -> [WorkspaceStore]) {
        self.stores = stores
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.3
        self.timer = timer
    }

    isolated deinit {
        timer?.invalidate()
    }

    func check() {
        for store in stores() {
            for pane in store.panes {
                pane.passwordAsked(store.isWatched(pane) ? nil : pane.session.passwordPrompt)
            }
        }
    }
}
