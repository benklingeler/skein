import AppKit
import Testing
@testable import TerminalPrototype

struct SidebarFoldTests {
    private let suite = "terminal-fold-\(UUID().uuidString)"

    /// Its views are measured, but the window never shows on the screen.
    private func makeController(_ defaults: UserDefaults) -> (SidebarSplitController, NSWindow, NSView) {
        let sidebar = NSViewController()
        sidebar.view = NSView()
        let content = NSViewController()
        content.view = NSView()
        let controller = SidebarSplitController(sidebar: sidebar, content: content, defaults: defaults)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        return (controller, window, sidebar.view)
    }

    private func resize(_ window: NSWindow, to width: CGFloat) {
        window.setContentSize(NSSize(width: width, height: 500))
        window.layoutIfNeeded()
    }

    @Test func aNarrowWindowFoldsTheSidebarAndAWideOneUnfoldsIt() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (controller, window, sidebar) = makeController(defaults)

        resize(window, to: 1000)
        #expect(!controller.isRail)
        #expect(sidebar.frame.width >= 200)
        resize(window, to: 700)
        #expect(controller.isRail)
        #expect(sidebar.frame.width == SidebarSplitController.railWidth)
        resize(window, to: 1000)
        #expect(!controller.isRail)
        #expect(sidebar.frame.width >= 200)
    }

    @Test func aRailChosenInAWideWindowStaysAfterARestart() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (controller, window, _) = makeController(defaults)
        resize(window, to: 1000)
        controller.toggle()
        #expect(controller.isRail)

        let (restarted, secondWindow, _) = makeController(defaults)
        resize(secondWindow, to: 1000)
        #expect(restarted.isRail)
    }

    @Test func unfoldingInANarrowWindowDoesNotChangeTheChoice() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "sidebarIsRail")
        let (controller, window, _) = makeController(defaults)
        resize(window, to: 700)
        controller.toggle()
        #expect(!controller.isRail)
        resize(window, to: 1000)
        #expect(controller.isRail)
    }
}
