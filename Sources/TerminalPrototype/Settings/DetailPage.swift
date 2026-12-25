import SwiftUI

/// The page of the settings window that says how much the window tells about the terminals.
struct DetailPage: View {
    let settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Level", selection: Binding(get: { settings.detailLevel }, set: settings.choose)) {
                    ForEach(DetailLevel.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(settings.detailLevel.summary)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Show") {
                ForEach(Detail.allCases, id: \.self) { detail in
                    Toggle(detail.name, isOn: Binding(
                        get: { settings.shows(detail) }, set: { settings.set(detail, to: $0) }
                    ))
                }
            }
            Section {
                Button("Reset to \(settings.detailLevel.name)") { settings.choose(settings.detailLevel) }
                    .disabled(settings.detailChanges.isEmpty)
            }
        }
        .formStyle(.grouped)
    }
}

private extension DetailLevel {
    var name: String {
        switch self {
        case .simple: "Simple"
        case .builder: "Builder"
        case .engineer: "Engineer"
        }
    }

    var summary: String {
        switch self {
        case .simple: "Plain words, for people who do not write code."
        case .builder: "For building with an agent: tools, folders and branches."
        case .engineer: "Every program with its exact CPU share and memory."
        }
    }
}

private extension Detail {
    var name: String {
        switch self {
        case .exactUsage: "CPU and memory in numbers"
        case .programs: "Programs in each terminal"
        case .toolNames: "Tool names, as in “Allow Bash?”"
        case .folderPaths: "Folder paths"
        case .gitBranch: "Git branch"
        case .allPorts: "Ports without a web page"
        }
    }
}
