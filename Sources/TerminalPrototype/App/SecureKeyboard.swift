import AppKit
import Carbon.HIToolbox

/// Keeps other apps from reading what is typed, as password fields do. It counts for the whole Mac, so it holds only
/// while the app is in front.
final class SecureKeyboard {
    var isWanted = false { didSet { update() } }
    private(set) var isOn = false
    private var isInFront = NSApp.isActive

    init() {
        for (name, isInFront) in [
            (NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false),
        ] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isInFront = isInFront
                    self?.update()
                }
            }
        }
    }

    /// macOS counts the calls, so each one that turns it on needs exactly one that turns it off.
    private func update() {
        let isNeeded = isWanted && isInFront
        guard isNeeded != isOn else { return }
        let status = isNeeded ? EnableSecureEventInput() : DisableSecureEventInput()
        if status == noErr { isOn = isNeeded }
    }
}
