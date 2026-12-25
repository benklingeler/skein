import AppKit
import GhosttyTerminal

/// One shell with the view that draws it.
final class TerminalSession {
    let view: NSView

    var onTitleChange: ((String) -> Void)?
    var onDirectoryChange: ((String) -> Void)?
    var onFocus: (() -> Void)?
    var onCommandFinish: (() -> Void)?
    var onExit: (() -> Void)?

    private let terminal: TerminalView

    init(directory: String, environment: [String: String]) {
        terminal = TerminalView(frame: .zero)
        view = terminal
        terminal.configuration = TerminalSurfaceOptions(
            workingDirectory: directory,
            envVars: environment,
            context: .split
        )
        terminal.delegate = self
        terminal.controller = TerminalEngine.controller
    }

    func focus() {
        terminal.acquireProgrammaticFocus()
    }

    /// A hidden session keeps running but stops drawing.
    func setVisible(_ visible: Bool) {
        terminal.setSurfaceVisible(visible)
    }

    /// The scrollback and the screen as plain text.
    var text: String { surface?.readScreenText() ?? "" }

    func paste(_ text: String) {
        terminal.paste(text: text)
    }

    func perform(_ action: Action) {
        _ = surface?.performBindingAction(action.rawValue)
    }

    enum Action: String {
        case increaseFontSize = "increase_font_size:1"
        case decreaseFontSize = "decrease_font_size:1"
        case resetFontSize = "reset_font_size"
        case clear = "clear_screen"
    }

    private weak var surface: TerminalSurface?
}

extension TerminalSession: TerminalSurfaceLifecycleDelegate {
    func terminalDidAttachSurface(_ surface: TerminalSurface) {
        self.surface = surface
    }

    func terminalDidDetachSurface() {
        surface = nil
    }
}

extension TerminalSession: TerminalSurfaceTitleDelegate, TerminalSurfacePwdDelegate {
    func terminalDidChangeTitle(_ title: String) {
        onTitleChange?(title)
    }

    func terminalDidChangeWorkingDirectory(_ path: String) {
        onDirectoryChange?(path)
    }
}

extension TerminalSession: TerminalSurfaceFocusDelegate, TerminalSurfaceCloseDelegate {
    func terminalDidChangeFocus(_ focused: Bool) {
        if focused { onFocus?() }
    }

    func terminalDidClose(processAlive _: Bool) {
        onExit?()
    }
}

extension TerminalSession: TerminalSurfaceCommandFinishedDelegate {
    func terminalDidFinishCommand(exitCode _: Int?, durationNanos _: UInt64) {
        onCommandFinish?()
    }
}

extension TerminalSession: TerminalSurfaceOpenURLHandlingDelegate {
    func terminalShouldHandleOpenURL(_ url: String, kind _: TerminalOpenURLKind) -> Bool {
        guard let url = URL(string: url),
              ["http", "https", "mailto"].contains(url.scheme?.lowercased())
        else { return false }
        return NSWorkspace.shared.open(url)
    }
}

extension TerminalSession: TerminalSurfaceClipboardConfirmationDelegate {
    func terminalDidRequestClipboardConfirmation(_ request: TerminalClipboardConfirmationRequest) {
        guard let window = view.window else { return request.respond(allow: false) }
        let alert = NSAlert()
        let confirm: String
        switch request.kind {
        case .paste:
            alert.messageText = "Paste text that could run commands?"
            confirm = "Paste"
        case .osc52Read:
            alert.messageText = "A program wants to read the clipboard"
            confirm = "Allow"
        case .osc52Write:
            alert.messageText = "A program wants to change the clipboard"
            confirm = "Allow"
        }
        alert.informativeText = String(request.contents.prefix(400))
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            request.respond(allow: response == .alertFirstButtonReturn)
        }
    }
}
