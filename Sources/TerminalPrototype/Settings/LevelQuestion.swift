import AppKit
import SwiftUI

/// Asks a new user how much the window should tell about the terminals.
struct LevelQuestion: View {
    let settings: AppSettings
    let onAnswer: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("How much should Skein show?").font(.headline)
                Text("You can change this later in the settings.").foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ForEach(DetailLevel.allCases, id: \.self) { level in
                    Button { settings.choose(level) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(level.name).fontWeight(.medium)
                            Text(level.summary).font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.roundedRectangle(radius: 8))
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 420)
        .onChange(of: settings.asksForLevel, onAnswer)
    }

    /// Stays open until there is a level, also if it is chosen somewhere else.
    static func ask(_ settings: AppSettings, in window: NSWindow) {
        guard settings.asksForLevel == true else { return }
        let sheet = NSWindow()
        sheet.contentViewController = NSHostingController(
            rootView: LevelQuestion(settings: settings) { [weak window, weak sheet] in
                if let sheet { window?.endSheet(sheet) }
            }
        )
        // Without this, Quit would do nothing until there is an answer.
        sheet.preventsApplicationTerminationWhenModal = false
        window.beginSheet(sheet)
    }
}
