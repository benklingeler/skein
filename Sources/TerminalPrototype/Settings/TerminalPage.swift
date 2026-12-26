import SwiftUI

struct TerminalPage: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section("Shell") {
                Picker(selection: $settings.shell) {
                    Text("Login shell (\(UserShell.name(of: UserShell.login)))").tag(String?.none)
                    ForEach(shells, id: \.self) { Text(title(of: $0)).tag(String?.some($0)) }
                } label: {
                    Explained("New terminals start", "The login shell is the one of your account on this Mac. Open "
                        + "terminals keep the shell they started with. The bash of macOS has no menu of completions "
                        + "and no questions with #, a bash from version 5 on has both.")
                }
            }
            Section("Keyboard and mouse") {
                Picker(selection: $settings.optionKey) {
                    Text("Types characters").tag(AppSettings.OptionKey.characters)
                    Text("Left one is Alt").tag(AppSettings.OptionKey.left)
                    Text("Right one is Alt").tag(AppSettings.OptionKey.right)
                    Text("Both are Alt").tag(AppSettings.OptionKey.both)
                } label: {
                    Explained("Option key", "Programs such as Emacs and tmux use Alt for shortcuts. "
                        + "On many keyboards, Option is also the way to type characters such as @, | and ~.")
                }
                Toggle("Copy text when it is selected", isOn: $settings.copiesOnSelect)
                Toggle(isOn: $settings.securesKeyboard) {
                    Explained("Secure keyboard entry", "Keeps other apps from reading what you type while Skein is in "
                        + "front. Apps that expand text or have shortcuts of their own do not get your keys then. "
                        + "While a program asks for a password, it is always on.")
                }
            }
            Section("Output") {
                Toggle("Keep the command in view while scrolling", isOn: $settings.pinsCommand)
                Picker(selection: $settings.scrollbackMegabytes) {
                    ForEach(sizes, id: \.self) { Text("\($0) MB").tag($0) }
                } label: {
                    Explained("Keep up to", "How much of its output each terminal keeps to scroll back to. "
                        + "Open terminals keep the size they started with.")
                }
                Toggle(isOn: $settings.restoresOutput) {
                    Explained("Show it again after a restart", "Skein saves the last 2,000 lines of each terminal on "
                        + "this Mac when you quit it, and deletes them once they show again.")
                }
            }
            Section("Notifications") {
                Toggle(isOn: $settings.notifiesLongCommands) {
                    Explained("Tell me when a long command ends", "For commands that took longer than "
                        + "\(AttentionNotifier.longCommand) seconds, if you are not looking at their terminal then.")
                }
            }
            Section("Other apps") {
                HotkeyRow(settings: settings)
                DefaultTerminalRow()
            }
            Section("Other computers") {
                Toggle(isOn: $settings.adaptsSSH) {
                    Explained("Use a common terminal type with ssh", "Few servers know the type of this terminal, "
                        + "and programs there refuse to start. With this, ssh calls it xterm-256color.")
                }
            }
        }
        .formStyle(.grouped)
    }

    /// With the chosen one, even if it is no longer there.
    private var shells: [String] {
        let installed = UserShell.installed()
        return installed + [settings.shell].compactMap { $0 }.filter { !installed.contains($0) }
    }

    /// With the folder where the name alone does not say which one it is.
    private func title(of shell: String) -> String {
        let name = UserShell.name(of: shell)
        guard UserShell.isThere(shell) else { return "\(name) (not installed)" }
        let isOnly = shells.filter { UserShell.name(of: $0) == name }.count == 1
        return isOnly ? name : "\(name) in \(URL(filePath: shell).deletingLastPathComponent().path)"
    }

    private var sizes: [Int] {
        Set([10, 25, 50, 100, 250]).union([settings.scrollbackMegabytes]).sorted()
    }
}

/// The name of a setting with more about it behind a question mark.
struct Explained: View {
    let title: String
    let text: String
    @State private var isOpen = false

    init(_ title: String, _ text: String) {
        self.title = title
        self.text = text
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            IconButton(label: "About “\(title)”", symbol: "questionmark.circle") { isOpen = true }
                .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 280, alignment: .leading)
                        .padding(14)
                }
        }
    }
}
