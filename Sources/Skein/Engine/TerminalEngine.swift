import CoreGraphics
import Foundation
import GhosttyKit
import GhosttyTerminal

/// The Ghostty instance behind terminals. Only the Engine folder knows about the Ghostty package.
final class TerminalEngine {
    /// The one of the app.
    static let shared = TerminalEngine()

    let controller = TerminalController(
        configuration: TerminalEngine.fixed,
        theme: TerminalTheme(light: TerminalColors.light.configuration, dark: TerminalColors.dark.configuration)
    )

    init() { controller.setTerminalConfiguration(Self.configuration(for: AppSettings())) }

    /// Changes all its terminals at once. Only the size of the scrollback waits for new ones.
    func apply(_ settings: AppSettings) {
        controller.setTheme(TerminalTheme(
            light: TerminalColors.light(settings).configuration, dark: TerminalColors.dark(settings).configuration
        ))
        controller.setTerminalConfiguration(Self.configuration(for: settings))
    }

    /// Ends the search in a terminal, for which Ghostty waits until the thread of the search has ended.
    ///
    /// That thread first has to tell the main thread something, and all terminals share one short queue for that. A
    /// program that rings the bell all the time keeps the queue full. If the main thread waited too, nobody would empty
    /// it, and the app would stop for good. So another thread waits, and this one takes care of the queue.
    func endSearch(in surface: TerminalSurface) {
        // Safe, because the main thread does nothing else with the terminal until the search is over.
        guard let handle = surface.handle else { return }
        nonisolated(unsafe) let terminal = handle
        let isOver = DispatchSemaphore(value: 0)
        // Not a shared thread: animations of macOS can hold all of them while they wait for the main thread.
        let thread = Thread {
            let action = "end_search"
            _ = ghostty_surface_binding_action(terminal, action, UInt(action.utf8.count))
            isOver.signal()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        while isOver.wait(timeout: .now() + .milliseconds(1)) == .timedOut { controller.tick() }
    }

    /// Around the text, in points.
    static let padding = CGSize(width: 12, height: 10)

    /// What no setting changes.
    private static let fixed = TerminalConfiguration { config in
        // Ghostty's default shortcuts would swallow the app's own menu shortcuts.
        config.withCustom("keybind", "clear")
        for binding in lineEditing + scrolling + selecting { config.withCustom("keybind", binding) }
        config.withWindowPaddingX(Int(padding.width))
        config.withWindowPaddingY(Int(padding.height))
        config.withCustom("window-padding-balance", "true")
        // The cursor has the shape from the settings at the prompt too.
        config.withCustom("shell-integration-features", "no-cursor")
    }

    /// The Mac's keys for moving by word and line, as Ghostty has them. Shells know only the characters they send.
    private static let lineEditing = [
        "alt+arrow_left=esc:b", "alt+arrow_right=esc:f",
        "super+arrow_left=text:\\x01", "super+arrow_right=text:\\x05", "super+backspace=text:\\x15",
    ]

    private static let scrolling = [
        "super+page_up=scroll_page_up", "super+page_down=scroll_page_down",
        "super+home=scroll_to_top", "super+end=scroll_to_bottom",
    ]

    /// Without a selection, the keys are for the program in the terminal.
    private static let selecting = [
        ("arrow_left", "left"), ("arrow_right", "right"), ("arrow_up", "up"), ("arrow_down", "down"),
        ("page_up", "page_up"), ("page_down", "page_down"), ("home", "home"), ("end", "end"),
    ].map { "performable:shift+\($0)=adjust_selection:\($1)" }

    private static func configuration(for settings: AppSettings) -> TerminalConfiguration {
        TerminalConfiguration { config in
            if let family = settings.fontFamily { config.withFontFamily(family) }
            config.withFontSize(Float(settings.fontSize))
            config.withCustom("adjust-cell-height", "\(settings.lineHeight - 100)%")
            config.withBackgroundOpacity(settings.layerOpacity)
            config.withCursorStyle(settings.cursorShape.style)
            config.withCursorStyleBlink(settings.cursorBlinks)
            config.withCustom("scrollback-limit", "\(settings.scrollbackMegabytes * 1_000_000)")
            config.withCustom("copy-on-select", settings.copiesOnSelect ? "clipboard" : "false")
            config.withCustom("macos-option-as-alt", settings.optionKey.value)
        }
    }
}

extension TerminalSurface {
    /// The terminal in Ghostty's own interface, which the package keeps to itself.
    var handle: ghostty_surface_t? {
        Mirror(reflecting: self).children.first { $0.label == "surface" }?.value as? ghostty_surface_t
    }
}

private extension AppSettings.CursorShape {
    var style: TerminalCursorStyle {
        switch self {
        case .block: .block
        case .bar: .bar
        case .underline: .underline
        }
    }
}

private extension AppSettings.OptionKey {
    var value: String {
        switch self {
        case .characters: "false"
        case .left: "left"
        case .right: "right"
        case .both: "true"
        }
    }
}
