import AppKit
import Carbon.HIToolbox

/// Keeps other apps from reading what is typed, as password fields do. It counts for the whole Mac, so it holds only
/// while the app is in front: always if the user wants that, and otherwise while a program asks for a password.
final class SecureKeyboard {
    var isWanted = false { didSet { update() } }
    private(set) var isOn = false
    private var isInFront: Bool
    private var watch: Timer?
    private let asksForPassword: () -> Bool
    private let turn: (_ on: Bool) -> OSStatus

    init(
        isInFront: Bool = NSApp.isActive,
        turn: @escaping (_ on: Bool) -> OSStatus = { $0 ? EnableSecureEventInput() : DisableSecureEventInput() },
        asksForPassword: @escaping () -> Bool
    ) {
        self.isInFront = isInFront
        self.turn = turn
        self.asksForPassword = asksForPassword
        for (name, isInFront) in [
            (NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false),
        ] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appChanged(isInFront: isInFront) }
            }
        }
        appChanged(isInFront: isInFront)
    }

    func appChanged(isInFront: Bool) {
        self.isInFront = isInFront
        watch?.invalidate()
        watch = nil
        if isInFront {
            // Nothing tells when a program stops showing what is typed.
            let watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            watch.tolerance = 0.05
            self.watch = watch
        }
        update()
    }

    /// macOS counts the calls, so each one that turns it on needs exactly one that turns it off.
    private func update() {
        let isNeeded = isInFront && (isWanted || asksForPassword())
        guard isNeeded != isOn else { return }
        if turn(isNeeded) == noErr { isOn = isNeeded }
    }
}
