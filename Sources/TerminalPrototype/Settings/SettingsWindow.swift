import AppKit
import SwiftUI

extension AppSettings.Appearance {
    /// Nil follows the Mac.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// The window behind "Settings…". Every change applies at once, so there is nothing to save.
final class SettingsWindowController: NSWindowController {
    init(services: ShellServices, shortcuts: MenuShortcuts) {
        let settings = services.settings
        let tabs = SettingsTabs()
        tabs.tabStyle = .toolbar
        tabs.add("Appearance", "paintpalette", height: 462, AppearancePage(settings: settings))
        tabs.add("Terminal", "terminal", height: 814, TerminalPage(settings: settings))
        tabs.add("Commands", "text.cursor", height: 456, CommandsPage(settings: settings, services: services))
        tabs.add(Page.snippets.rawValue, "curlybraces", height: 440, SnippetsPage(store: services.snippets))
        tabs.add(Page.layouts.rawValue, "rectangle.split.2x1", height: 440, LayoutsPage(store: services.layouts))
        tabs.add(Page.git.rawValue, "arrow.triangle.branch", height: 640, GitPage(settings: settings, git: services.git))
        tabs.add("Shortcuts", "keyboard", height: 520, ShortcutsPage(settings: settings, shortcuts: shortcuts))
        tabs.add("Detail", "list.bullet.indent", height: 440, DetailPage(settings: settings))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        super.init(window: window)
        tabs.fitWindow(animates: false)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    enum Page: String {
        case snippets = "Snippets"
        case layouts = "Layouts"
        case git = "Git"
    }

    func open(_ page: Page) {
        guard let tabs = contentViewController as? NSTabViewController,
              let index = tabs.tabViewItems.firstIndex(where: { $0.label == page.rawValue }) else { return }
        tabs.selectedTabViewItemIndex = index
    }
}

/// Pages of different heights. The window takes the one of the open page and keeps its upper edge in place.
private final class SettingsTabs: NSTabViewController {
    private static let width: CGFloat = 520

    func add(_ title: String, _ symbol: String, height: CGFloat, _ page: some View) {
        let controller = NSHostingController(rootView: page)
        controller.sizingOptions = []
        controller.title = title
        controller.preferredContentSize = NSSize(width: Self.width, height: height)
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        addTabViewItem(item)
    }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        fitWindow(animates: view.window?.isVisible == true && !Motion.isReduced)
    }

    func fitWindow(animates: Bool) {
        guard let window = view.window, tabViewItems.indices.contains(selectedTabViewItemIndex),
              let page = tabViewItems[selectedTabViewItemIndex].viewController else { return }
        window.title = page.title ?? ""
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: page.preferredContentSize))
        let screen = window.screen?.visibleFrame ?? .infinite
        frame.size.height = min(frame.height, screen.height)
        frame.origin = NSPoint(x: window.frame.minX, y: max(screen.minY, window.frame.maxY - frame.height))
        window.setFrame(frame, display: true, animate: animates)
    }
}
