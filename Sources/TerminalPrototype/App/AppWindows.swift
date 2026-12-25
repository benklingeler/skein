import AppKit
import Observation

/// The windows of the app. Each has its own workspaces in a file of its own; the history, the snippets and the
/// settings are the same in all of them.
@Observable
final class AppWindows {
    private(set) var controllers: [MainWindowController] = []
    /// The one that was in front last. The menus and other apps work with it.
    @ObservationIgnored private(set) var current: MainWindowController?

    /// Called for every new window before it shows.
    @ObservationIgnored var onOpen: ((MainWindowController) -> Void)?
    /// Called when another window comes to the front.
    @ObservationIgnored var onChange: ((MainWindowController) -> Void)?

    @ObservationIgnored private var isShown = false
    @ObservationIgnored private var isQuitting = false
    @ObservationIgnored private let folder: URL
    @ObservationIgnored let services: ShellServices
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeSession: WorkspaceStore.SessionFactory

    private static let mainName = "main"
    private static let frontKey = "frontWindow"

    init(
        folder: URL, services: ShellServices, defaults: UserDefaults = .standard,
        makeSession: @escaping WorkspaceStore.SessionFactory
    ) {
        self.folder = folder
        self.services = services
        self.defaults = defaults
        self.makeSession = makeSession
    }

    var stores: [WorkspaceStore] { controllers.map(\.store) }
    var panes: [Pane] { stores.flatMap(\.panes) }

    // MARK: - Files

    /// The first window keeps the file from before there could be several.
    private static func mainFile(in folder: URL) -> URL { folder.appending(path: "workspaces.json") }

    private static func otherFiles(in folder: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: folder.appending(path: "windows"), includingPropertiesForKeys: nil
        )
        return (files ?? []).filter { $0.pathExtension == "json" && !$0.lastPathComponent.contains("unreadable") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Whether there are windows from an earlier start.
    static func areSaved(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: mainFile(in: folder).path(percentEncoded: false))
            || !otherFiles(in: folder).isEmpty
    }

    private func file(named name: String) -> URL {
        name == Self.mainName ? Self.mainFile(in: folder) : folder.appending(path: "windows/\(name).json")
    }

    // MARK: - Opening

    /// Opens the windows from before the last quit, or the first one. None is on screen yet.
    func restore() {
        let others = Self.otherFiles(in: folder).map { $0.deletingPathExtension().lastPathComponent }
        let hasMain = others.isEmpty || FileManager.default.fileExists(
            atPath: Self.mainFile(in: folder).path(percentEncoded: false)
        )
        for name in (hasMain ? [Self.mainName] : []) + others {
            let store = WorkspaceStore(file: file(named: name), services: services, makeSession: makeSession)
            add(store, name: name)
            store.open(store.active)
        }
        let front = defaults.string(forKey: Self.frontKey)
        makeCurrent(controllers.first { $0.name == front } ?? controllers[0])
    }

    /// Shows all windows, the current one in front, and from now on every new one.
    func show() {
        isShown = true
        for controller in controllers where controller !== current { controller.showWindow(nil) }
        current?.showWindow(nil)
    }

    /// Opens a window with a new workspace in a folder.
    func open(folder: String) {
        open(with: Workspace(name: "", hasOwnName: false, folder: folder))
    }

    /// Gives a workspace a window of its own. Its terminals go on.
    func move(_ workspace: Workspace, from store: WorkspaceStore) {
        guard store.workspaces.count > 1, store.workspaces.contains(where: { $0 === workspace }) else { return }
        workspace.isFolded = false
        store.release(workspace)
        open(with: workspace)
    }

    /// Gives a workspace to another window. Its terminals go on, and a window without workspaces closes.
    func move(_ workspace: Workspace, from store: WorkspaceStore, to other: WorkspaceStore) {
        guard store !== other, let source = controllers.first(where: { $0.store === store }),
              let target = controllers.first(where: { $0.store === other }),
              store.workspaces.contains(where: { $0 === workspace }) else { return }
        workspace.isFolded = false
        store.release(workspace)
        other.take(workspace)
        makeCurrent(target)
        if isShown { target.showWindow(nil) }
        if store.workspaces.isEmpty { source.close() }
    }

    private func open(with workspace: Workspace) {
        let before = current?.window
        // Sorted by name, they come back in the order in which they were opened.
        let name = "\(Int(Date.now.timeIntervalSince1970 * 1000))"
        let store = WorkspaceStore(
            file: file(named: name), services: services, first: workspace, makeSession: makeSession
        )
        let controller = add(store, name: name)
        store.open(workspace)
        if let before, let window = controller.window {
            window.setFrame(before.styleMask.contains(.fullScreen) ? window.frame : before.frame, display: false)
            window.cascadeTopLeft(from: window.cascadeTopLeft(from: .zero))
        }
        makeCurrent(controller)
        if isShown { controller.showWindow(nil) }
    }

    @discardableResult
    private func add(_ store: WorkspaceStore, name: String) -> MainWindowController {
        // Until it comes to the front, its agents have to send notices.
        store.isWindowActive = false
        let controller = MainWindowController(store: store, name: name, windows: self, defaults: defaults)
        controllers.append(controller)
        onOpen?(controller)
        return controller
    }

    func makeCurrent(_ controller: MainWindowController) {
        guard current !== controller else { return }
        current = controller
        onChange?(controller)
    }

    // MARK: - Moving between them

    /// The next terminal in any window where an agent waits.
    func nextWaiting(from store: WorkspaceStore) -> (store: WorkspaceStore, pane: Pane)? {
        store.nextWaiting(besides: others(than: store))
    }

    /// The stores of the other windows, first of those that were opened after this one.
    func others(than store: WorkspaceStore) -> [WorkspaceStore] {
        let stores = stores
        guard let index = stores.firstIndex(where: { $0 === store }) else { return stores }
        return Array(stores[(index + 1)...] + stores[..<index])
    }

    // MARK: - Closing

    /// A window that is not the last one takes its workspaces with it, so it asks first while something runs there.
    func shouldClose(_ controller: MainWindowController) -> Bool {
        guard controllers.count > 1 else {
            NSApp.terminate(nil)
            return false
        }
        let work = RunningWork(in: controller.store.panes)
        guard !work.isEmpty, let window = controller.window else { return true }
        let alert = NSAlert()
        alert.messageText = "Close this window?"
        alert.informativeText = work.closeText
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { window.close() }
        }
        return false
    }

    func closed(_ controller: MainWindowController) {
        guard !isQuitting, controllers.count > 1, let index = controllers.firstIndex(where: { $0 === controller })
        else { return }
        controllers.remove(at: index)
        NSWindow.removeFrame(usingName: controller.name)
        let next = controllers[max(0, index - 1)]
        next.store.remember(controller.store.end())
        if current === controller { makeCurrent(next) }
    }

    /// From here on macOS closes the windows, which has to leave their files alone.
    func willQuit() {
        isQuitting = true
    }

    func saveForQuit() {
        willQuit()
        defaults.set(current?.name, forKey: Self.frontKey)
        let all = panes
        for store in stores { store.saveForQuit(besides: all) }
    }
}
