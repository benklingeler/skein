import AppKit
import Carbon.HIToolbox

/// Listens for the keys of the user in every app. This old way needs no permission to read the keyboard, unlike a
/// monitor for all key events.
final class GlobalHotkey {
    var keys: Hotkey? {
        didSet { if keys != oldValue { register() } }
    }

    private(set) var isRegistered = false
    private let pressed: () -> Void
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(pressed: @escaping () -> Void) {
        self.pressed = pressed
    }

    isolated deinit {
        keys = nil
        register()
        if let handler { RemoveEventHandler(handler) }
    }

    private func register() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        isRegistered = false
        guard let keys else { return }
        listen()
        let id = EventHotKeyID(signature: OSType(0x736B_6E20), id: 1)
        let status = RegisterEventHotKey(
            UInt32(keys.keyCode), keys.carbonModifiers, id, GetEventDispatcherTarget(), 0, &registration
        )
        isRegistered = status == noErr
        if !isRegistered { NSLog("The keys that show the app could not be registered: %d", status) }
    }

    private func listen() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, _, owner in
            guard let owner else { return OSStatus(eventNotHandledErr) }
            // Carbon calls its handlers on the main thread.
            MainActor.assumeIsolated { Unmanaged<GlobalHotkey>.fromOpaque(owner).takeUnretainedValue().pressed() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
