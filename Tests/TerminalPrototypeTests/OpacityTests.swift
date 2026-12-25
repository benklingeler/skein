import AppKit
import Testing
@testable import TerminalPrototype

/// The desktop shows through the window if the settings say so.
struct OpacityTests {
    @Test func theFrameAndTheTerminalTogetherHaveTheChosenOpacity() {
        let settings = AppSettings()
        #expect(settings.layerOpacity == 1)
        settings.opacity = 75
        #expect(settings.layerOpacity == 0.5)
    }

    @Test func aSavedOpacityStaysInTheRange() throws {
        let suite = "opacity-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).opacity == 100)
        defaults.set(5, forKey: "setting.opacity")
        #expect(AppSettings(defaults: defaults).opacity == 60)
        AppSettings(defaults: defaults).opacity = 85
        #expect(AppSettings(defaults: defaults).opacity == 85)
    }

    @Test func theWindowIsSolidUntilTheSettingChangesAndInFullScreen() async throws {
        let store = WorkspaceStore(
            file: FileManager.default.temporaryDirectory.appending(path: "terminal-opacity-\(UUID().uuidString).json")
        ) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        let controller = MainWindowController(store: store)
        let window = try #require(controller.window)
        let blur = try #require(window.contentView?.subviews.first as? NSVisualEffectView)
        #expect(window.isOpaque)
        #expect(blur.isHidden)

        store.services.settings.opacity = 80
        let end = ContinuousClock.now + .seconds(2)
        while window.isOpaque, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!window.isOpaque)
        #expect(!blur.isHidden)

        controller.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
        #expect(window.isOpaque)
        #expect(blur.isHidden)
        controller.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification))
        #expect(!window.isOpaque)
    }
}
