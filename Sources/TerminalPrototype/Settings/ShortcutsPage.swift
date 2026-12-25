import AppKit
import SwiftUI

struct ShortcutsPage: View {
    let settings: AppSettings
    let shortcuts: MenuShortcuts
    @State private var recorder = KeyRecorder()
    @State private var refusal: (command: String, text: String)?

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
            let shortcut = shortcuts.shortcut(of: command)
            HStack(spacing: 4) {
                if shortcuts.isChanged(command) {
                    IconButton(label: "Reset \(command.title)", symbol: "arrow.counterclockwise") {
                        stop()
                        change(command, to: command.standard)
                    }
                }
                RecordedKeys(symbols: shortcut?.symbols, isRecording: recorder.recorded == command.id) {
                    recorder.recorded == command.id ? stop() : record(command)
                }
                .accessibilityLabel("Shortcut for \(command.title)")
            }
        } label: {
            Text(command.title)
            if let refusal, refusal.command == command.id { Text(refusal.text) }
        }
    }

    private func record(_ command: MenuShortcuts.Command) {
        refusal = nil
        recorder.record(command.id) { event in
            let shortcut = event.flatMap { Shortcut(pressed: $0) }
            if event != nil, shortcut == nil {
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
        recorder.stop()
        refusal = nil
    }
}

/// Shows keys and starts to record others.
struct RecordedKeys: View {
    let symbols: String?
    let isRecording: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(isRecording ? "Type keys" : symbols ?? "None")
                .foregroundStyle(symbols == nil || isRecording ? .secondary : .primary)
                .frame(minWidth: 72)
        }
        .help("Click, then type the new keys. Delete takes the shortcut away.")
    }
}
