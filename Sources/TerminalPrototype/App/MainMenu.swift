import AppKit

enum MainMenu {
    static func make(appName: String, controller: MainWindowController) -> NSMenu {
        let menu = NSMenu()
        for submenu in [
            appMenu(appName),
            shellMenu(controller),
            editMenu(controller),
            viewMenu(controller),
            goMenu(controller),
            windowMenu(),
        ] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }

    private static func appMenu(_ name: String) -> NSMenu {
        let menu = NSMenu(title: name)
        menu.addItem(item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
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
        menu.addItem(item("Open File…", #selector(MainWindowController.openFile), "o", target: controller))
        menu.addItem(.separator())
        menu.addItem(item("Split Right", #selector(MainWindowController.splitRight), "d", target: controller))
        menu.addItem(item(
            "Split Down", #selector(MainWindowController.splitDown), "d", [.command, .shift], target: controller
        ))
        menu.addItem(.separator())
        menu.addItem(item("Close Terminal", #selector(MainWindowController.closePane), "w", target: controller))
        return menu
    }

    private static func editMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Cut", #selector(NSText.cut), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste), "v"))
        menu.addItem(item("Select All", #selector(NSResponder.selectAll), "a"))
        menu.addItem(.separator())
        menu.addItem(item("Clear", #selector(MainWindowController.clearTerminal), "k", target: controller))
        return menu
    }

    private static func viewMenu(_ controller: MainWindowController) -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item(
            "Fold Sidebar", #selector(MainWindowController.toggleSidebar), "s", [.command, .control],
            target: controller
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
        let backTab = UnicodeScalar(NSBackTabCharacter).map { String(Character($0)) } ?? ""
        menu.addItem(item(
            "Previous Terminal", #selector(MainWindowController.previousPane), backTab, [.control, .shift],
            target: controller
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
            let character = UnicodeScalar(key).map { String(Character($0)) } ?? ""
            menu.addItem(item(title, action, character, [.command, .option], target: controller))
        }
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.miniaturize), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.zoom)))
        return menu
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
