import AppKit

enum MainMenu {
    static func make(appName: String, controller: MainWindowController) -> NSMenu {
        let menu = NSMenu()
        let (windows, help) = (windowMenu(controller), helpMenu(appName))
        for submenu in [
            appMenu(appName, controller),
            shellMenu(controller),
            editMenu(controller),
            commandMenu(controller),
            gitMenu(controller),
            viewMenu(controller),
            goMenu(controller),
            windows,
            help,
        ] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        // macOS adds its own entries to these, such as the places for the window and the search in all menus.
        NSApp.windowsMenu = windows
        NSApp.helpMenu = help
        return menu
    }

    /// Lets the commands work in another window.
    static func retarget(_ menu: NSMenu, to controller: MainWindowController) {
        for item in menu.items.compactMap(\.submenu).flatMap(\.items) where item.target is MainWindowController {
            item.target = controller
        }
    }

    private static func appMenu(_ name: String, _ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: name)
        menu.addItem(item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(AppDelegate.showSettings), ","))
        menu.addItem(item(
            "Secure Keyboard Entry", #selector(MainWindowController.toggleSecureKeyboard), target: controller
        ))
        menu.addItem(item("Install sk and Agent Hooks", #selector(MainWindowController.installAgentHooks), target: controller))
        menu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu(title: "Services")
        NSApp.servicesMenu = services.submenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(item("Hide \(name)", #selector(NSApplication.hide), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications)))
        menu.addItem(.separator())
        menu.addItem(item("Quit \(name)", #selector(NSApplication.terminate), "q"))
        return menu
    }

    private static func shellMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Shell")
        menu.addItem(item("New Tab", #selector(MainWindowController.newTab), "t", target: controller))
        menu.addItem(item("New Workspace", #selector(MainWindowController.newWorkspace), "n", target: controller))
        menu.addItem(item(
            "New Workspace in Folder…", #selector(MainWindowController.newWorkspaceInFolder), target: controller
        ))
        menu.addItem(item(
            "New Window", #selector(MainWindowController.newWindow), "n", [.command, .shift], target: controller
        ))
        menu.addItem(item("Open File…", #selector(MainWindowController.openFile), "o", target: controller))
        menu.addItem(.separator())
        menu.addItem(item("Open Layout…", #selector(MainWindowController.searchLayouts), target: controller))
        menu.addItem(item("Save Workspace as Layout…", #selector(MainWindowController.saveAsLayout), target: controller))
        menu.addItem(.separator())
        menu.addItem(item("Split Right", #selector(MainWindowController.splitRight), "d", target: controller))
        menu.addItem(item(
            "Split Down", #selector(MainWindowController.splitDown), "d", [.command, .shift], target: controller
        ))
        menu.addItem(item(
            "Even Out Splits", #selector(MainWindowController.evenOutSplits), "0", [.command, .control],
            target: controller
        ))
        menu.addItem(item(
            "Zoom Split", #selector(MainWindowController.zoomSplit), "\r", [.command, .shift], target: controller
        ))
        menu.addItem(item(
            "Type in All Splits", #selector(MainWindowController.typeInAllSplits), "i", [.command, .option],
            target: controller
        ))
        for (title, action, key) in [
            ("Move Divider Left", #selector(MainWindowController.moveDividerLeft), NSLeftArrowFunctionKey),
            ("Move Divider Right", #selector(MainWindowController.moveDividerRight), NSRightArrowFunctionKey),
            ("Move Divider Up", #selector(MainWindowController.moveDividerUp), NSUpArrowFunctionKey),
            ("Move Divider Down", #selector(MainWindowController.moveDividerDown), NSDownArrowFunctionKey),
        ] {
            menu.addItem(item(title, action, character(key), [.command, .control], target: controller))
        }
        menu.addItem(.separator())
        menu.addItem(item("Save Output…", #selector(MainWindowController.saveOutput), "s", target: controller))
        menu.addItem(.separator())
        menu.addItem(item(
            "Rename Terminal…", #selector(MainWindowController.renameTerminal), "r", [.command, .shift],
            target: controller
        ))
        menu.addItem(item("Rename Workspace…", #selector(MainWindowController.renameWorkspace), target: controller))
        menu.addItem(item(
            "Move Tab Up", #selector(MainWindowController.moveTabUp), character(NSUpArrowFunctionKey),
            [.command, .shift], target: controller
        ))
        menu.addItem(item(
            "Move Tab Down", #selector(MainWindowController.moveTabDown), character(NSDownArrowFunctionKey),
            [.command, .shift], target: controller
        ))
        menu.addItem(item(
            "Move Workspace to New Window", #selector(MainWindowController.moveWorkspaceToNewWindow),
            target: controller
        ))
        let otherWindows = NSMenuItem(title: "Move Workspace to Window", action: nil, keyEquivalent: "")
        let delegate = OtherWindows()
        otherWindows.submenu = NSMenu(title: otherWindows.title)
        otherWindows.submenu?.delegate = delegate
        // The menu does not keep its delegate.
        otherWindows.representedObject = delegate
        menu.addItem(otherWindows)
        menu.addItem(.separator())
        menu.addItem(item("Close Terminal", #selector(MainWindowController.closePane), "w", target: controller))
        menu.addItem(item("Close Workspace", #selector(MainWindowController.closeWorkspace), target: controller))
        // Without a target it also closes the settings.
        menu.addItem(item("Close Window", #selector(NSWindow.performClose), "w", [.command, .shift]))
        menu.addItem(item(
            "Reopen Closed Terminal", #selector(MainWindowController.reopenClosed), "t", [.command, .shift],
            target: controller
        ))
        return menu
    }

    private static func editMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Edit")
        // For the fields. AppKit has no names for them.
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste), "v"))
        menu.addItem(item("Select All", #selector(NSResponder.selectAll), "a"))
        menu.addItem(.separator())
        menu.addItem(item("Find…", #selector(MainWindowController.find), "f", target: controller))
        menu.addItem(item("Find Next", #selector(MainWindowController.findNext), "g", target: controller))
        menu.addItem(item(
            "Find Previous", #selector(MainWindowController.findPrevious), "g", [.command, .shift], target: controller
        ))
        menu.addItem(item(
            "Use Selection for Find", #selector(MainWindowController.useSelectionForFind), "e", target: controller
        ))
        menu.addItem(item(
            "Find in All Terminals…", #selector(MainWindowController.searchOutput), "f", [.command, .shift],
            target: controller
        ))
        menu.addItem(item(
            "Pick from Output…", #selector(MainWindowController.pickFromOutput), "e", [.command, .shift],
            target: controller
        ))
        menu.addItem(.separator())
        menu.addItem(item("Clear", #selector(MainWindowController.clearTerminal), "k", target: controller))
        menu.addItem(item(
            "Reset Terminal", #selector(MainWindowController.resetTerminal), "r", [.command, .option], target: controller
        ))
        return menu
    }

    private static func commandMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Command")
        menu.addItem(item(
            "Search Commands…", #selector(MainWindowController.searchCommands), "p", [.command, .shift],
            target: controller
        ))
        menu.addItem(item(
            "Search History…", #selector(MainWindowController.searchHistory), "h", [.command, .shift],
            target: controller
        ))
        menu.addItem(.separator())
        menu.addItem(item(
            "Snippets…", #selector(MainWindowController.searchSnippets), "s", [.command, .shift], target: controller
        ))
        menu.addItem(item("Save as Snippet…", #selector(MainWindowController.saveAsSnippet), target: controller))
        menu.addItem(.separator())
        menu.addItem(item("Write a Command…", #selector(MainWindowController.writeCommand), "i", target: controller))
        menu.addItem(item(
            "Fix Last Command", #selector(MainWindowController.fixLastCommand), "i", [.command, .shift],
            target: controller
        ))
        menu.addItem(.separator())
        menu.addItem(item(
            "Previous Command", #selector(MainWindowController.previousCommand), character(NSUpArrowFunctionKey),
            target: controller
        ))
        menu.addItem(item(
            "Next Command", #selector(MainWindowController.nextCommand), character(NSDownArrowFunctionKey),
            target: controller
        ))
        menu.addItem(item(
            "Copy Last Output", #selector(MainWindowController.copyLastOutput), "c", [.command, .shift],
            target: controller
        ))
        return menu
    }

    private static func gitMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Git")
        menu.addItem(item(
            "Changes", #selector(MainWindowController.showChanges), "g", [.command, .control], target: controller
        ))
        menu.addItem(item(
            "Switch Branch…", #selector(MainWindowController.switchBranch), "b", [.command, .control], target: controller
        ))
        menu.addItem(item("History", #selector(MainWindowController.showHistory), target: controller))
        menu.addItem(.separator())
        menu.addItem(item(
            "Sync", #selector(MainWindowController.syncRepository), "y", [.command, .control], target: controller
        ))
        menu.addItem(item("Fetch", #selector(MainWindowController.fetchRepository), target: controller))
        menu.addItem(item("New Pull Request…", #selector(MainWindowController.openRequest), target: controller))
        menu.addItem(.separator())
        menu.addItem(item("Open on GitHub or GitLab", #selector(MainWindowController.openOnHost), target: controller))
        menu.addItem(item("Copy Web Address", #selector(MainWindowController.copyWebAddress), target: controller))
        menu.addItem(.separator())
        menu.addItem(item("New Repository…", #selector(MainWindowController.createRepository), target: controller))
        menu.addItem(item("Clone Repository…", #selector(MainWindowController.cloneRepository), target: controller))
        menu.addItem(item(
            "Open Repository…", #selector(MainWindowController.openRepository), "o", [.command, .shift], target: controller
        ))
        menu.addItem(item(
            "Repositories", #selector(MainWindowController.showRepositories), "r", [.command, .control], target: controller
        ))
        menu.addItem(.separator())
        menu.addItem(item("Accounts…", #selector(MainWindowController.showAccounts), target: controller))
        return menu
    }

    private static func viewMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item(
            "Fold Sidebar", #selector(MainWindowController.toggleSidebar), "s", [.command, .control],
            target: controller
        ))
        menu.addItem(item(
            "Hide Status Bar", #selector(MainWindowController.toggleStatusBar), "/", target: controller
        ))
        menu.addItem(.separator())
        menu.addItem(item("Bigger Text", #selector(MainWindowController.increaseFontSize), "+", target: controller))
        menu.addItem(item("Smaller Text", #selector(MainWindowController.decreaseFontSize), "-", target: controller))
        menu.addItem(item("Default Text Size", #selector(MainWindowController.resetFontSize), "0", target: controller))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen), "f", [.command, .control]))
        return menu
    }

    private static func goMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Go")
        menu.addItem(item(
            "Next Terminal", #selector(MainWindowController.nextPane), "\t", .control, target: controller
        ))
        // Shift turns Tab into a character of its own.
        menu.addItem(item(
            "Previous Terminal", #selector(MainWindowController.previousPane), character(NSBackTabCharacter),
            [.control, .shift], target: controller
        ))
        menu.addItem(item(
            "Next Waiting Terminal", #selector(MainWindowController.nextWaitingPane), "u", [.command, .shift],
            target: controller
        ))
        menu.addItem(.separator())
        for index in 0 ..< 9 {
            let entry = item(
                "Terminal \(index + 1)", #selector(MainWindowController.openPane), "\(index + 1)", target: controller
            )
            entry.tag = index
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        for index in 0 ..< 9 {
            let entry = item(
                "Workspace \(index + 1)", #selector(MainWindowController.openWorkspace), "\(index + 1)",
                [.command, .option], target: controller
            )
            entry.tag = index
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let arrows: [(String, Selector, Int)] = [
            ("Focus Left", #selector(MainWindowController.focusLeft), NSLeftArrowFunctionKey),
            ("Focus Right", #selector(MainWindowController.focusRight), NSRightArrowFunctionKey),
            ("Focus Up", #selector(MainWindowController.focusUp), NSUpArrowFunctionKey),
            ("Focus Down", #selector(MainWindowController.focusDown), NSDownArrowFunctionKey),
        ]
        for (title, action, key) in arrows {
            menu.addItem(item(title, action, character(key), [.command, .option], target: controller))
        }
        return menu
    }

    private static func windowMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.miniaturize), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.zoom)))
        menu.addItem(item("Keep in Front", #selector(MainWindowController.keepInFront), target: controller))
        return menu
    }

    private static func helpMenu(_ name: String) -> NSMenu {
        let menu = NSMenu(title: "Help")
        for (title, page) in [
            ("\(name) Help", "https://github.com/benklingeler/skein#readme"),
            ("Report a Problem", "https://github.com/benklingeler/skein/issues"),
            ("\(name) Website", "https://skein.synode.dev"),
        ] {
            let entry = item(title, #selector(AppDelegate.openPage))
            entry.representedObject = URL(string: page)
            menu.addItem(entry)
        }
        return menu
    }

    private static func character(_ key: Int) -> String {
        UnicodeScalar(key).map { String(Character($0)) } ?? ""
    }

    private static func item(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }
}

/// The other windows, each called after the workspace that is open in it.
private final class OtherWindows: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // The commands beside it always belong to the window in front.
        let controller = menu.supermenu?.items.lazy.compactMap { $0.target as? MainWindowController }.first
        for store in controller?.store.otherWindows?() ?? [] {
            let item = NSMenuItem(
                title: store.active.name, action: #selector(MainWindowController.moveWorkspaceToWindow),
                keyEquivalent: ""
            )
            item.target = controller
            item.representedObject = store
            menu.addItem(item)
        }
        if menu.items.isEmpty { menu.addItem(NSMenuItem(title: "No Other Window", action: nil, keyEquivalent: "")) }
    }
}
