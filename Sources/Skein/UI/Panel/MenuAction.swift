import AppKit
import SwiftUI

/// An entry of a menu that opens at a button or with a right click.
struct MenuAction {
    let title: String
    let isEnabled: Bool
    let act: () -> Void

    init(_ title: String, isEnabled: Bool = true, act: @escaping () -> Void) {
        self.title = title
        self.isEnabled = isEnabled
        self.act = act
    }
}

extension NSMenu {
    /// Lines divide the groups. Groups without entries are left out.
    convenience init(_ groups: [[MenuAction]]) {
        self.init()
        autoenablesItems = false
        for group in groups where !group.isEmpty {
            if !items.isEmpty { addItem(.separator()) }
            for action in group { addItem(Self.item(for: action)) }
        }
    }

    private static func item(for action: MenuAction) -> NSMenuItem {
        let target = MenuTarget(act: action.act)
        let item = NSMenuItem(title: action.title, action: #selector(MenuTarget.chosen), keyEquivalent: "")
        item.isEnabled = action.isEnabled
        item.target = target
        // The target itself is a weak reference.
        item.representedObject = target
        return item
    }
}

private final class MenuTarget: NSObject {
    private let act: () -> Void

    init(act: @escaping () -> Void) {
        self.act = act
    }

    @objc func chosen(_: Any?) { act() }
}

extension View {
    /// The entries that a button shows in its menu, with a right click.
    func contextMenu(_ groups: [[MenuAction]]) -> some View {
        contextMenu {
            ForEach(Array(groups.filter { !$0.isEmpty }.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                ForEach(group, id: \.title) { action in
                    Button(action.title, action: action.act).disabled(!action.isEnabled)
                }
            }
        }
    }
}

extension NSPasteboard {
    static func copy(_ text: String) {
        general.clearContents()
        general.setString(text, forType: .string)
    }
}
