import AppKit
import SwiftUI

struct ShortcutsPage: View {
    let settings: AppSettings
    let shortcuts: MenuShortcuts
    /// The command that waits for keys.
    @State private var recorded: String?
    @State private var refusal: (command: String, text: String)?
    @State private var monitor: Any?

    var body: some View {
        Form {
            ForEach(menus, id: \.self) { menu in
                Section(menu) {
                    ForEach(shortcuts.commands.filter { $0.menu == menu }) { row($0) }
                }
            }
            Section {
                Button("Reset All") {
                    stop()
                    shortcuts.resetAll()
                }
                .disabled(settings.shortcuts.isEmpty)
            }
        }
        .formStyle(.grouped)
        .onDisappear(perform: stop)
    }

    private var menus: [String] {
        shortcuts.commands.map(\.menu).reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    private func row(_ command: MenuShortcuts.Command) -> some View {
        LabeledContent {
            HStack(spacing: 4) {
                if shortcuts.isChanged(command) {
                    IconButton(label: "Reset \(command.title)", symbol: "arrow.counterclockwise") {
                        stop()
                        change(command, to: command.standard)
                    }
                }
                Button {
                    recorded == command.id ? stop() : record(command)
                } label: {
                    Text(recorded == command.id ? "Type keys" : shortcuts.shortcut(of: command)?.symbols ?? "None")
                        .foregroundStyle(shortcuts.shortcut(of: command) == nil || recorded == command.id
                            ? .secondary : .primary)
                        .frame(minWidth: 72)
                }
                .help("Click, then type the new keys. Delete takes the shortcut away.")
                .accessibilityLabel("Shortcut for \(command.title)")
            }
        } label: {
            Text(command.title)
            if let refusal, refusal.command == command.id { Text(refusal.text) }
        }
    }

    private func record(_ command: MenuShortcuts.Command) {
        stop()
        recorded = command.id
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            // A click elsewhere ends it. One on the button itself does too, by its own action.
            guard event.type == .keyDown else { return event }
            pressed(event, for: command)
            return nil
        }
    }

    private func pressed(_ event: NSEvent, for command: MenuShortcuts.Command) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        switch event.charactersIgnoringModifiers {
        case "\u{1B}" where isPlain: stop()
        case "\u{7F}" where isPlain:
            stop()
            change(command, to: nil)
        default:
            guard let shortcut = Shortcut(pressed: event) else {
                refusal = (command.id, "Use Command. The terminal needs the other keys.")
                return
            }
            stop()
            change(command, to: shortcut)
        }
    }

    private func change(_ command: MenuShortcuts.Command, to shortcut: Shortcut?) {
        let owner = shortcuts.change(command, to: shortcut)
        refusal = owner.map { (command.id, "\(shortcut?.symbols ?? "") belongs to \($0).") }
    }

    private func stop() {
        recorded = nil
        refusal = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
