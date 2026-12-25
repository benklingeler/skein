import SwiftUI

/// The keys that show and hide the app from every other one.
struct HotkeyRow: View {
    let settings: AppSettings
    @State private var recorder = KeyRecorder()
    @State private var refusal: Hotkey.Refusal?

    var body: some View {
        LabeledContent {
            RecordedKeys(
                symbols: settings.hotkey.flatMap { Hotkey($0) }?.shortcut.symbols, isRecording: recorder.recorded != nil
            ) {
                recorder.recorded == nil ? record() : stop()
            }
            .accessibilityLabel("Keys that show or hide Skein")
        } label: {
            Explained("Show or hide Skein", "These keys bring Skein to the front from every app, "
                + "and hide it when it is in front already.")
            if let refusal { Text(refusal.text) }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        refusal = nil
        recorder.record("hotkey") { event in
            do throws(Hotkey.Refusal) {
                let hotkey: Hotkey? = if let event { try Hotkey(pressed: event) } else { nil }
                stop()
                settings.hotkey = hotkey?.text
            } catch {
                refusal = error
            }
        }
    }

    private func stop() {
        recorder.stop()
        refusal = nil
    }
}

/// Which app opens what others hand to a terminal.
struct DefaultTerminalRow: View {
    @State private var name = DefaultTerminal.name
    @State private var isThisApp = DefaultTerminal.isThisApp
    @State private var problem: String?

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Text(isThisApp ? "Skein" : name ?? "None").foregroundStyle(.secondary)
                if !isThisApp { Button("Use Skein", action: take) }
            }
        } label: {
            Explained("Open ssh links and .command files", "Other apps hand these to a terminal. "
                + "macOS asks you once more before it changes the app for them.")
            if let problem { Text(problem) }
        }
        // The user can change it in the Finder too.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in read() }
    }

    private func take() {
        problem = nil
        Task {
            do {
                try await DefaultTerminal.becomeThisApp()
            } catch {
                problem = "Not changed. \(error.localizedDescription)"
            }
            read()
        }
    }

    private func read() {
        name = DefaultTerminal.name
        isThisApp = DefaultTerminal.isThisApp
    }
}
