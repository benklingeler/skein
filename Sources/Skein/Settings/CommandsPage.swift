import SwiftUI

struct CommandsPage: View {
    @Bindable var settings: AppSettings
    let services: ShellServices
    @State private var isClearing = false

    var body: some View {
        Form {
            Section("Completions") {
                Toggle("Show a menu with Tab", isOn: $settings.completesOnTab)
                Toggle("Show it while typing", isOn: $settings.completesWhileTyping)
                    .disabled(!settings.completesOnTab)
                Toggle("Suggest earlier commands in gray", isOn: $settings.suggestsFromHistory)
            }
            Section("Command suggestions") {
                Picker(selection: $settings.assistant) {
                    Text("First one found").tag(AppSettings.Assistant.automatic)
                    Divider()
                    ForEach(CommandAssistant.allCases, id: \.self) { assistant in
                        if let choice = AppSettings.Assistant(rawValue: assistant.rawValue) {
                            Text(assistant.title).tag(choice)
                        }
                    }
                    Divider()
                    Text("Off").tag(AppSettings.Assistant.off)
                } label: {
                    Explained("Written by", "Type # and what you want to do, then Tab. The agent gets the question, the "
                        + "folder and the names of its project files. To fix a command it also gets that command and "
                        + "the end of its output. The agent runs on this Mac with your own account. All but Ollama "
                        + "send this to their provider.")
                }
                if settings.assistant != .off {
                    LabeledContent("Program") {
                        if let found = services.assistant {
                            Text((found.program.path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        } else {
                            Text(missing)
                        }
                    }
                }
            }
            Section("History") {
                Toggle(isOn: $settings.keepsHistory) {
                    Explained("Keep commands after quitting", "Skein keeps its own list, for suggestions and search. "
                        + "Only you can read the file. The history of your shell is not changed.")
                }
                LabeledContent("\(services.history.records.count.formatted(.number.locale(.interface))) commands") {
                    Button("Clear…") { isClearing = true }.disabled(services.history.records.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear the command history of Skein?", isPresented: $isClearing) {
            Button("Clear", role: .destructive) { services.history.clear() }
        } message: {
            Text("This cannot be undone. The history of your shell stays.")
        }
    }

    private var missing: String {
        CommandAssistant(rawValue: settings.assistant.rawValue).map { "\($0.title) is not installed" }
            ?? "None is installed"
    }
}
