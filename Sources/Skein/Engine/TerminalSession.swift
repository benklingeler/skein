import AppKit
import GhosttyTerminal

/// One shell with the view that draws it.
final class TerminalSession {
    let view: NSView

    /// The shell starts when the view first enters a window.
    var onStart: (() -> Void)?
    var onTitleChange: ((String) -> Void)?
    var onDirectoryChange: ((String) -> Void)?
    var onFocus: (() -> Void)?
    var onCommandFinish: (() -> Void)?
    var onExit: (() -> Void)?
    /// A clicked link that is no web address, such as a file path.
    var onOpenFile: ((String) -> Void)?
    /// A program asks for a system notification with a title and a text.
    var onNotification: ((String, String) -> Void)?
    var onBell: (() -> Void)?

    /// Looks at a key before the terminal gets it, and returns whether it took it.
    var onKey: ((NSEvent) -> Bool)? {
        get { terminal.onKey }
        set { terminal.onKey = newValue }
    }

    /// Asked before text is pasted from the menu, and returns whether it was taken care of.
    var onPaste: (() -> Bool)? {
        get { terminal.onPaste }
        set { terminal.onPaste = newValue }
    }

    /// Called after a click that selected nothing.
    var onClick: (() -> Void)? {
        get { terminal.onClick }
        set { terminal.onClick = newValue }
    }

    /// The title of the terminal, for VoiceOver.
    var readTitle: () -> String? {
        get { terminal.readTitle }
        set { terminal.readTitle = newValue }
    }

    /// The menu for a click with the right button, unless the program in the terminal wants the click.
    var makeMenu: (() -> NSMenu)?

    let display = TerminalDisplay()

    private let engine: TerminalEngine
    private let terminal: KeyedTerminalView
    private var cellSize = CGSize.zero

    /// Without a command it runs the login shell of the user.
    init(
        directory: String, environment: [String: String], command: String? = nil, engine: TerminalEngine = .shared
    ) {
        self.engine = engine
        terminal = KeyedTerminalView(frame: .zero)
        view = terminal
        terminal.configuration = TerminalSurfaceOptions(
            workingDirectory: directory,
            envVars: environment,
            command: command,
            context: .split
        )
        terminal.delegate = self
        terminal.controller = engine.controller
        terminal.hasSelection = { [weak self] in self?.surface?.hasSelection() == true }
        terminal.readSelection = { [weak self] in self?.selection }
        terminal.readText = { [weak self] in self?.readableText ?? ReadableText("", fromCursorRow: "", column: 0) }
        terminal.onMenu = { [weak self] in
            guard let self else { return nil }
            // As everywhere on the Mac, Shift gets the click past a program that uses the mouse.
            let isForProgram = surface?.isMouseCaptured == true && !NSEvent.modifierFlags.contains(.shift)
            return isForProgram ? nil : makeMenu?()
        }
    }

    isolated deinit { end() }

    /// Ends the shell and what runs in it. SwiftUI can hold a closed terminal for long, so this cannot wait until
    /// nobody does.
    func end() {
        // Without a device the shell never started.
        guard let surface, let device = device.flatMap(ProcessTable.terminal(at:)) else { return }
        self.surface = nil
        ClosedTerminal.end(terminal, surface: surface, device: device, engine: engine)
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

    /// What was scrolled out at the upper edge, the first lines below it and everything below it. Nil also when the
    /// program printed another line in the middle of the reading.
    func textAbove(next count: Int) -> (text: String, next: [String], below: String)? {
        guard display.scroll.offset > 0, let visible = surface?.readScreenText(fromRow: display.scroll.offset)
        else { return nil }
        let lineBreak = UInt8(ascii: "\n")
        func firstLines(of text: some Collection<UInt8>) -> [String] {
            text.split(separator: lineBreak, maxSplits: count, omittingEmptySubsequences: false).prefix(count)
                .map { String(decoding: $0, as: UTF8.self) }
        }
        // Counted in lines from the end, as a program can change its last line at any time.
        let all = text.utf8
        var start = all.startIndex
        var breaksBelow = visible.utf8.count { $0 == lineBreak }
        for index in all.indices.reversed() where all[index] == lineBreak {
            if breaksBelow == 0 {
                start = all.index(after: index)
                break
            }
            breaksBelow -= 1
        }
        // The upper edge can lie in the middle of a long line.
        let next = firstLines(of: visible.utf8)
        let lines = firstLines(of: all[start...])
        guard let first = lines.first, let edge = next.first, first.hasSuffix(edge),
              lines.dropFirst().elementsEqual(next.dropFirst()) else { return nil }
        let hidden = all[..<all.index(start, offsetBy: first.utf8.count - edge.utf8.count)]
        return (String(decoding: hidden, as: UTF8.self), next, visible)
    }

    var selection: String? { surface?.hasSelection() == true ? surface?.readSelection() : nil }

    /// The last rows with the place of the cursor.
    private var readableText: ReadableText {
        let first = max(0, display.scroll.total - ReadableText.rowLimit)
        let text = surface?.readScreenText(fromRow: first) ?? ""
        guard let frame = cursorFrame else { return ReadableText(text, fromCursorRow: "", column: 0) }
        // The rows begin below the edge that the engine leaves free. The cursor is in the lowest ones, wherever the
        // text is scrolled to.
        let row = Int((terminal.bounds.height - frame.midY - TerminalEngine.padding.height) / frame.height)
        let top = max(0, display.scroll.total - display.scroll.visible)
        // The engine names the middle of the cell.
        let column = Int((frame.minX - TerminalEngine.padding.width) / frame.width)
        return ReadableText(text, fromCursorRow: surface?.readScreenText(fromRow: top + max(0, row)) ?? "", column: column)
    }

    /// Selects and returns what the command under the click of the menu has printed.
    func selectOutputAtMenu() -> String? {
        guard surface?.isMouseCaptured != true else { return nil }
        terminal.selectOutput(at: terminal.menuPoint)
        return selection
    }

    /// The web address or path under the click of the menu.
    var linkAtMenu: String? {
        guard surface?.isMouseCaptured != true else { return nil }
        return terminal.withLink(at: terminal.menuPoint) { display.link }
    }

    /// Never with the default app of the Mac for anything but web and mail, as a link can also name a script.
    func open(link: String) {
        if Self.isWebLink(link), let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        } else {
            onOpenFile?(link)
        }
    }

    static func isWebLink(_ link: String) -> Bool {
        ["http", "https", "mailto"].contains(URL(string: link)?.scheme?.lowercased())
    }

    /// The terminal device of the shell, such as "/dev/ttys004", once it runs.
    var device: String? { terminal.ttyName.flatMap { $0.isEmpty ? nil : $0 } }

    /// How the terminal treats what is typed, set by the program that reads it.
    var inputModes: tcflag_t? {
        guard let device else { return nil }
        let file = Darwin.open(device, O_RDONLY | O_NOCTTY | O_NONBLOCK)
        guard file >= 0 else { return nil }
        defer { Darwin.close(file) }
        var settings = termios()
        return tcgetattr(file, &settings) == 0 ? settings.c_lflag : nil
    }

    /// Whether a program reads a whole line without showing it, as sudo and ssh do with a password. A shell at its
    /// prompt does not show the keys either, but reads them one by one.
    var asksForPassword: Bool {
        guard let modes = inputModes else { return false }
        return modes & tcflag_t(ICANON) != 0 && modes & tcflag_t(ECHO) == 0
    }

    /// The line in which a program asks for a password. Some programs also hide the keys while they work, but do not
    /// end their last line like a question.
    var passwordPrompt: String? {
        guard asksForPassword else { return nil }
        let first = max(0, display.scroll.total - display.scroll.visible)
        let lines = (surface?.readScreenText(fromRow: first) ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = lines.last(where: { !$0.isEmpty }), let end = last.last, ":：?>".contains(end) else {
            return nil
        }
        return last
    }

    func paste(_ text: String) {
        terminal.paste(text: text)
    }

    /// Pastes like ⌘V does, which asks first if the text could run commands.
    func pasteFromClipboard() {
        _ = surface?.performBindingAction("paste_from_clipboard")
    }

    /// Types a key that was pressed in another terminal.
    func receive(_ event: NSEvent) {
        terminal.receive(event)
    }

    /// Moves the text so that a row is the first visible one, counted from the start of the output.
    func scroll(toRow row: Int) {
        surface?.scrollToRow(UInt(max(0, row)))
    }

    /// Sends characters as they are, control characters too, as if they came from the keyboard.
    func send(_ characters: String) {
        let escaped = characters.unicodeScalars.map { character in
            switch character {
            case "\\": "\\\\"
            case _ where character.value < 32 || character.value == 127:
                "\\x" + (character.value < 16 ? "0" : "") + String(character.value, radix: 16)
            default: String(character)
            }
        }
        _ = surface?.performBindingAction("text:" + escaped.joined())
    }

    /// The cell of the cursor in the coordinates of the view.
    var cursorFrame: CGRect? {
        guard let window = terminal.window, cellSize.width > 0 else { return nil }
        let onScreen = terminal.firstRect(forCharacterRange: NSRange(), actualRange: nil)
        let origin = terminal.convert(window.convertPoint(fromScreen: onScreen.origin), from: nil)
        return CGRect(origin: origin, size: cellSize)
    }

    func perform(_ action: Action) {
        _ = surface?.performBindingAction(action.rawValue)
    }

    enum Action: String {
        case increaseFontSize = "increase_font_size:1"
        case decreaseFontSize = "decrease_font_size:1"
        case resetFontSize = "reset_font_size"
        case clear = "clear_screen"
        case reset
        case previousPrompt = "jump_to_prompt:-1"
        case nextPrompt = "jump_to_prompt:1"
    }

    private(set) lazy var search = TerminalSearch { [weak self] in self?.performSearch($0) }

    private func performSearch(_ action: String) {
        guard let surface else { return }
        // Without a text the search ends too.
        if action == "end_search" || action == "search:" {
            engine.endSearch(in: surface)
        } else {
            surface.performBindingAction(action)
        }
    }

    private weak var surface: TerminalSurface?
}

extension TerminalSession: TerminalSurfaceLifecycleDelegate {
    func terminalDidAttachSurface(_ surface: TerminalSurface) {
        self.surface = surface
        onStart?()
    }

    func terminalDidDetachSurface() {
        surface = nil
    }
}

extension TerminalSession: TerminalSurfaceGridResizeDelegate {
    func terminalDidResize(_ size: TerminalGridMetrics) {
        let scale = terminal.window?.backingScaleFactor ?? 2
        cellSize = CGSize(width: CGFloat(size.cellWidthPixels) / scale, height: CGFloat(size.cellHeightPixels) / scale)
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
        display.progressed(to: nil)
        terminal.textChanged()
        onCommandFinish?()
    }
}

extension TerminalSession: TerminalSurfaceMouseShapeDelegate {
    func terminalDidChangeMouseShape(_ shape: TerminalMouseShape) {
        terminal.cursor = switch shape {
        case .pointer: .pointingHand
        case .default, .other: .arrow
        case .notAllowed: .operationNotAllowed
        case .text: .iBeam
        }
    }
}

extension TerminalSession: TerminalSurfaceSearchDelegate {
    /// Only for Ghostty's own shortcuts, which the app turns off.
    func terminalDidStartSearch(needle _: String?) {}
    func terminalDidEndSearch() {}

    func terminalDidUpdateSearchTotal(_ total: Int?) {
        search.found(total: total)
    }

    func terminalDidUpdateSearchSelected(_ selected: Int?) {
        search.moved(to: selected)
    }
}

extension TerminalSession: TerminalSurfaceDesktopNotificationDelegate, TerminalSurfaceBellDelegate {
    func terminalDidRequestDesktopNotification(title: String, body: String) {
        onNotification?(title, body)
    }

    func terminalDidRingBell() {
        onBell?()
    }
}

extension TerminalSession: TerminalSurfaceOpenURLHandlingDelegate {
    /// Always handled here: Ghostty would open anything with its default app.
    func terminalShouldHandleOpenURL(_ text: String, kind _: TerminalOpenURLKind) -> Bool {
        open(link: text)
        return true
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
