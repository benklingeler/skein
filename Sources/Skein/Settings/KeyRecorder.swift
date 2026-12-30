import AppKit
import Observation

/// Takes the next keys for a setting. Escape and a click elsewhere end it.
@Observable
final class KeyRecorder {
    /// The setting that waits for keys.
    private(set) var recorded: String?
    @ObservationIgnored private var monitor: Any?

    /// Hands over each key with its modifiers until "stop", and nil for Delete.
    func record(_ setting: String, pressed: @escaping (NSEvent?) -> Void) {
        stop()
        recorded = setting
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            // A click elsewhere ends it. One on the button itself does too, by its own action.
            guard event.type == .keyDown else { return event }
            let isPlain = event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
            switch event.charactersIgnoringModifiers {
            case "\u{1B}" where isPlain: self?.stop()
            case "\u{7F}" where isPlain:
                self?.stop()
                pressed(nil)
            default: pressed(event)
            }
            return nil
        }
    }

    func stop() {
        recorded = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
