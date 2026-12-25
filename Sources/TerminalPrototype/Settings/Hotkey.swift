import AppKit
import Carbon.HIToolbox

/// Keys that show and hide the app from every other one. macOS wants the place of the key on the keyboard, people
/// want to read its character.
struct Hotkey: Equatable {
    let keyCode: UInt16
    let shortcut: Shortcut

    enum Refusal: Error, Equatable {
        /// Without one of these, the key could not be typed any more.
        case needsModifier
        case usedByMacOS

        var text: String {
            switch self {
            case .needsModifier: "Use Command, Control or Option with it."
            case .usedByMacOS: "macOS uses these keys itself."
            }
        }
    }

    init(keyCode: UInt16, shortcut: Shortcut) {
        self.keyCode = keyCode
        self.shortcut = shortcut
    }

    init(pressed event: NSEvent) throws(Refusal) {
        let pressed = event.charactersIgnoringModifiers ?? ""
        // Without Shift, 1 is not "!". Arrows and the like would be control characters that way.
        let key = Shortcut.typesNothing(pressed) ? pressed : event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
        let shortcut = Shortcut(key: key, modifiers: event.modifierFlags)
        guard !key.isEmpty, !shortcut.modifiers.isDisjoint(with: [.command, .control, .option]) else {
            throw .needsModifier
        }
        self.init(keyCode: event.keyCode, shortcut: shortcut)
        if isUsedByMacOS { throw .usedByMacOS }
    }

    // MARK: - As the settings keep it

    /// Such as "49 control+option+ " for the space bar.
    init?(_ text: String) {
        let parts = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let keyCode = UInt16(parts[0]), let shortcut = Shortcut(String(parts[1])) else {
            return nil
        }
        self.init(keyCode: keyCode, shortcut: shortcut)
    }

    var text: String { "\(keyCode) \(shortcut.text)" }

    // MARK: - As macOS counts

    var carbonModifiers: UInt32 {
        let keys: [(NSEvent.ModifierFlags, Int)] = [
            (.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey),
        ]
        return keys.filter { shortcut.modifiers.contains($0.0) }.reduce(0) { $0 | UInt32($1.1) }
    }

    /// Spotlight and the like get their keys first, and the app would never hear of them.
    private var isUsedByMacOS: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else {
            return false
        }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true && $0[kHISymbolicHotKeyCode] as? Int == Int(keyCode)
                && $0[kHISymbolicHotKeyModifiers] as? Int == Int(carbonModifiers)
        }
    }
}
