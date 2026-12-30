import AppKit
import SwiftUI

/// The window with all repositories on this Mac. What is opened from it goes to the main window that was in front last.
final class RepositoriesWindowController: NSWindowController, NSWindowDelegate {
    private let model: RepositoriesModel
    private var reading: Task<Void, Never>?

    init(service: GitService, main: @escaping () -> MainWindowController?) {
        model = RepositoriesModel(service: service)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        super.init(window: window)
        window.title = "Repositories"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Palette.frame
        window.contentMinSize = NSSize(width: 700, height: 320)
        window.tabbingMode = .disallowed
        window.delegate = self
        let view = NSHostingView(rootView: RepositoriesView(model: model, actions: actions(main)))
        view.sizingOptions = []
        window.contentView = view
        window.center()
        window.setFrameAutosaveName("repositories")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    private func actions(_ main: @escaping () -> MainWindowController?) -> RepositoriesView.Actions {
        RepositoriesView.Actions(
            open: { main()?.goToWorkspace(in: $0.folder.root) },
            openTab: { main()?.openTab(in: $0.folder.root) },
            publish: { [weak self] in main()?.publish($0, over: self?.window) },
            create: { [weak self] in main()?.create(over: self?.window) },
            clone: { [weak self] in main()?.clone(over: self?.window) },
            chooseFolder: { [weak self] in self?.chooseFolder() },
            installGit: { main()?.installGit() },
            ask: { [weak self] question in
                if let window = self?.window { question.ask(in: window) }
            }
        )
    }

    /// Behind another app the window does not get the keyboard.
    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        read()
    }

    /// The user comes back, maybe from a terminal that changed something.
    func windowDidBecomeKey(_: Notification) { read() }

    func windowWillClose(_: Notification) { reading?.cancel() }

    private func read() {
        reading?.cancel()
        reading = Task { await model.refresh() }
    }

    private func chooseFolder() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Skein lists every repository in this folder."
        panel.prompt = "Choose"
        panel.beginSheetModal(for: window) { [model] response in
            guard response == .OK, let folder = panel.url else { return }
            model.service.settings.addProjectFolders([folder.path])
            Task { await model.refresh() }
        }
    }
}
