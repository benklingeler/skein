import AppKit

/// What the icon in the Dock offers: the terminals where an agent waits or has news, and new places. macOS adds the
/// windows itself.
enum DockMenu {
    static func make(for windows: AppWindows, activate: @escaping () -> Void = { NSApp.activate() }) -> NSMenu {
        let menu = NSMenu()
        for store in windows.stores {
            for pane in store.panes where pane.agent?.needsAttention == true {
                let title = [pane.displayTitle, pane.statusText()].compactMap(\.self).joined(separator: ": ")
                menu.addItem(item(title) {
                    store.show(pane)
                    activate()
                })
            }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        for (title, action) in [
            ("New Tab", { $0.newTab(nil) }), ("New Workspace", { $0.newWorkspace(nil) }),
            ("New Window", { $0.newWindow(nil) }),
        ] as [(String, (MainWindowController) -> Void)] {
            menu.addItem(item(title) { [weak windows] in
                guard let controller = windows?.current else { return }
                action(controller)
                windows?.current?.store.bringForward?()
                activate()
            })
        }
        return menu
    }

    private static func item(_ title: String, perform: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(Action.run), keyEquivalent: "")
        let action = Action(perform: perform)
        item.target = action
        // The target is weak.
        item.representedObject = action
        return item
    }

    private final class Action: NSObject {
        private let perform: () -> Void

        init(perform: @escaping () -> Void) {
            self.perform = perform
        }

        @objc func run() { perform() }
    }
}
