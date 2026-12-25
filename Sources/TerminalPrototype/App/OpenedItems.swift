import AppKit
import SkeinLink

/// What other apps ask for: folders, files and ssh links that open with Skein, and its services in the Finder.
/// The first of them can arrive before there is a window.
final class OpenedItems: NSObject {
    private var waiting: [(WorkspaceStore) -> Void] = []

    var store: WorkspaceStore? {
        didSet {
            guard let store else { return }
            waiting.forEach { $0(store) }
            waiting = []
        }
    }

    func open(_ urls: [URL]) {
        whenReady { store in
            let refused = urls.filter { !store.open($0) }
            if let link = refused.first { Self.refuse(link) }
        }
    }

    private func whenReady(_ action: @escaping (WorkspaceStore) -> Void) {
        if let store { action(store) } else { waiting.append(action) }
    }

    private static func refuse(_ link: URL) {
        let alert = NSAlert()
        alert.messageText = "This link cannot be opened"
        alert.informativeText = "Skein opens links of the form ssh://user@host:port. This one is “\(link.absoluteString.prefix(200))”."
        alert.runModal()
    }

    // MARK: - Services, by their names in Info.plist

    @objc func openTab(
        _ pasteboard: NSPasteboard, userData _: String, error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        serve(pasteboard, error) { store, folder in store.addTab(in: folder) }
    }

    @objc func openWorkspace(
        _ pasteboard: NSPasteboard, userData _: String, error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        serve(pasteboard, error) { store, folder in store.addWorkspace(folder: folder) }
    }

    /// For a file, the folder that it is in.
    private func serve(
        _ pasteboard: NSPasteboard, _ error: AutoreleasingUnsafeMutablePointer<NSString>,
        _ open: @escaping (WorkspaceStore, String) -> Void
    ) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        var folders: [String] = []
        for url in urls ?? [] {
            let folder = OpenRequest(path: url.path).isFolder ? url.path : url.deletingLastPathComponent().path
            if !folders.contains(folder) { folders.append(folder) }
        }
        guard !folders.isEmpty else {
            error.pointee = "There is no folder to open."
            return
        }
        whenReady { store in folders.forEach { open(store, $0) } }
        NSApp.activate()
    }
}
