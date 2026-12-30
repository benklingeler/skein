import AppKit
import CoreImage
import Foundation
import IOSurface
@testable import Skein

/// One pane of a real workspace store in its own off-screen window, driven with key events.
final class PaneHarness {
    enum Key {
        case `return`, endOfInput, escape, backspace, left, right, up, down, tab
    }

    struct Timeout: Error, CustomStringConvertible {
        let description: String
    }

    /// What the app brings for the agents, as it is in the repository.
    nonisolated static let agents = repository.appending(path: "Bundle/agents")
    nonisolated static let shellScript = repository.appending(path: "Bundle/shell/skein.zsh")
    nonisolated static let bashScript = repository.appending(path: "Bundle/shell/skein.bash")
    nonisolated static let fishScript = repository.appending(path: "Bundle/shell/skein.fish")
    private nonisolated static let repository = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    nonisolated static let plugin = agents.appending(path: "claude/plugins/skein")
    /// The sk command that was built with the tests.
    nonisolated static let command = Bundle(for: PaneHarness.self).bundleURL.deletingLastPathComponent().appending(path: "sk")

    let folder: URL
    let pane: Pane
    /// Every phase of the agent session so far, nil when there is none.
    private(set) var phases: [AgentStatus.Phase?] = [nil]
    /// Every distinct title the programs in the pane set, as sent.
    private(set) var titles: [String] = []
    private(set) var finishedCommands = 0
    private var isReady = false
    let store: WorkspaceStore
    private let integration: AgentIntegration
    private let relay: Relay
    private let window: NSWindow
    private var outputCount = 0

    /// Pass the folder of a harness that quit to start again with what it saved.
    init(
        directory: String? = nil, start: StartCommand? = nil, restarting previous: URL? = nil,
        size: NSSize = NSSize(width: 900, height: 600), services: ShellServices = ShellServices(),
        engine: TerminalEngine = .shared, shell: String = "/bin/zsh"
    ) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        // "swift test" sets it when its output is not a terminal; the shells would inherit it.
        unsetenv("NO_COLOR")
        let folder = previous
            ?? FileManager.default.temporaryDirectory.appending(path: "terminal-pane-\(UUID().uuidString)")
        self.folder = folder

        var receive: HookServer.Handler = { _, _ in }
        let relay = Relay()
        receive = { pane, event in relay.store?.received(event, for: pane) }
        let integration = try AgentIntegration(
            folder: folder, plugin: Self.plugin, sk: Self.command, shellScript: Self.shellScript,
            bashScript: Self.bashScript, fishScript: Self.fishScript, loginShell: shell,
            message: { pane, message in relay.store?.received(message, for: pane) },
            shell: { pane, message in
                // Without what is in it, as a question comes with all variables of the shell.
                relay.heard.append(String("\(message)".prefix { $0 != "(" }))
                return relay.store?.received(message, for: pane) ?? ""
            }, handler: receive
        )
        try await integration.start()
        integration.apply(services.settings)
        try Self.keepHistory(in: folder)
        self.integration = integration

        store = WorkspaceStore(
            file: folder.appending(path: "workspaces.json"), services: services
        ) { pane, directory, start in
            TerminalSession(
                directory: directory, environment: integration.environment(for: pane, start: start),
                command: integration.command, engine: engine
            )
        }
        relay.store = store
        self.relay = relay
        if previous == nil { store.active.folder = directory ?? folder.path }
        if start != nil { store.addTab(running: start) }
        store.open(store.active)
        pane = store.active.panes[0]

        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let updateTitle = pane.session.onTitleChange
        pane.session.onTitleChange = { [weak self] title in
            updateTitle?(title)
            if self?.titles.contains(title) == false { self?.titles.append(title) }
        }
        window.contentView = pane.session.view
        window.orderBack(nil)
        pane.session.focus()
        // The shell integration reports the folder right before each prompt, whatever the user's prompt looks like.
        let reportDirectory = pane.session.onDirectoryChange
        pane.session.onDirectoryChange = { [weak self] directory in
            reportDirectory?(directory)
            self?.isReady = true
        }
        let finishCommand = pane.session.onCommandFinish
        pane.session.onCommandFinish = { [weak self] in
            finishCommand?()
            self?.finishedCommands += 1
        }
        guard start == nil, previous == nil else { return }
        try await wait { self.isReady }
    }

    /// Gives the shells an empty history of their own. macOS sets HISTFILE in /etc/zshrc, over the environment,
    /// so this has to happen after the startup files: right before the first prompt. Until then they read the
    /// user's file. With a lock file that a killed shell left behind zsh would wait 10 s for it, so they use the
    /// other kind of lock.
    private static func keepHistory(in folder: URL) throws {
        let startup = try FileHandle(forWritingTo: folder.appending(path: "zsh/.zshenv"))
        defer { try? startup.close() }
        try startup.seekToEnd()
        try startup.write(contentsOf: Data("""

        setopt hist_fcntl_lock
        _test_history() {
            fc -p '\(folder.appending(path: "history").path)'
            precmd_functions=(${precmd_functions:#_test_history})
        }
        precmd_functions+=(_test_history)

        """.utf8))
    }

    var hasExited: Bool { store.active.panes.isEmpty }

    /// Until the shell reads single keys, the terminal itself edits the line and knows only a few of them.
    var isEditingLine: Bool {
        pane.session.inputModes.map { $0 & tcflag_t(ICANON) == 0 } ?? false
    }

    func forgetTitles() {
        titles = []
    }

    func close() {
        quit()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Ends the shell like quitting the app does and keeps the saved workspaces.
    func quit() {
        store.saveForQuit()
        integration.stop()
        window.contentView = nil
        window.close()
    }

    /// Clicks into the character at a row and column of the visible screen, counted from 0.
    func click(row: Int, column: Int, grid: (columns: Int, rows: Int), modifiers: NSEvent.ModifierFlags) throws {
        let view = pane.session.view
        let cell = NSSize(
            width: (view.bounds.width - 24) / Double(grid.columns), height: (view.bounds.height - 20) / Double(grid.rows)
        )
        let point = view.convert(
            NSPoint(
                x: 12 + (Double(column) + 0.5) * cell.width,
                y: view.bounds.height - 10 - (Double(row) + 0.5) * cell.height
            ),
            to: nil
        )
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ) else { throw Timeout(description: "no mouse event") }
            return event
        }
        view.mouseMoved(with: try event(.mouseMoved))
        view.mouseDown(with: try event(.leftMouseDown))
        view.mouseUp(with: try event(.leftMouseUp))
    }

    /// Clicks on a text in the line that is being typed.
    func click(on text: String, grid: (columns: Int, rows: Int), at place: Int = #line) async throws {
        // The shell reports a line before it draws it.
        try await wait(at: place) { self.place(of: text) != nil }
        guard let (row, column) = self.place(of: text) else { throw Timeout(description: "\(text) is gone") }
        try click(row: row, column: column, grid: grid, modifiers: [])
    }

    /// Where the line behind the prompt shows a text. What was typed before the first prompt is on the screen a second
    /// time, above it and without a prompt.
    private func place(of text: String) -> (row: Int, column: Int)? {
        let line = pane.shell.line.trimmingCharacters(in: .whitespaces)
        let rows = pane.session.text.split(separator: "\n", omittingEmptySubsequences: false)
        guard !line.isEmpty, let row = rows.lastIndex(where: { $0.contains(line) }),
              let start = rows[row].range(of: line)?.lowerBound, start > rows[row].startIndex,
              let found = rows[row][start...].range(of: text)
        else { return nil }
        return (row, rows[row].distance(from: rows[row].startIndex, to: found.lowerBound))
    }

    /// The size of the terminal in characters, as the shell knows it. Clears the screen, as a line that goes on in the
    /// next row counts as one in the text.
    func grid() async throws -> (columns: Int, rows: Int) {
        let size = try await output(of: "echo $COLUMNS $LINES;").split(separator: " ").compactMap { Int($0) }
        guard size.count == 2 else { throw Timeout(description: "no size") }
        let count = finishedCommands
        type("clear")
        press(.return)
        try await wait { finishedCommands > count && pane.shell.isAtPrompt && !pane.session.text.contains("COLUMNS") }
        return (size[0], size[1])
    }

    /// Types a command and returns what it printed.
    func output(of command: String) async throws -> String {
        outputCount += 1
        let file = folder.appending(path: "output-\(outputCount)")
        let done = folder.appending(path: "done-\(outputCount)")
        type("{ \(command) } > \(file.path); touch \(done.path)")
        press(.return)
        try await wait { FileManager.default.fileExists(atPath: done.path) }
        return try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines)
    }

    func type(_ text: String) {
        for character in text {
            let stroke = GermanKeyboard.stroke(for: character)
            send(String(character), plain: stroke.plain, keyCode: stroke.keyCode, modifiers: stroke.modifiers)
        }
    }

    /// Option and a letter, as macOS reports it: the character that Option would type is not the letter.
    func pressAlt(_ key: String, keyCode: UInt16) {
        send("∫", plain: key, keyCode: keyCode, modifiers: .option)
    }

    func press(_ key: String, keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) {
        send(key, plain: key, keyCode: keyCode, modifiers: modifiers)
    }

    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) {
        let arrow = modifiers.union([.function, .numericPad])
        switch key {
        case .return: send("\r", plain: "\r", keyCode: 36, modifiers: modifiers)
        case .endOfInput: send("\u{4}", plain: "d", keyCode: 2, modifiers: .control)
        case .escape: send("\u{1B}", plain: "\u{1B}", keyCode: 53, modifiers: modifiers)
        case .backspace: send("\u{7F}", plain: "\u{7F}", keyCode: 51, modifiers: modifiers)
        case .left: send("\u{F702}", plain: "\u{F702}", keyCode: 123, modifiers: arrow)
        case .right: send("\u{F703}", plain: "\u{F703}", keyCode: 124, modifiers: arrow)
        case .up: send("\u{F700}", plain: "\u{F700}", keyCode: 126, modifiers: arrow)
        case .down: send("\u{F701}", plain: "\u{F701}", keyCode: 125, modifiers: arrow)
        case .tab: send("\t", plain: "\t", keyCode: 48, modifiers: modifiers)
        }
    }

    func paste(_ text: String) {
        pane.session.paste(text)
    }

    func resize(to size: NSSize) {
        window.setContentSize(size)
    }

    /// The engine clears the prompt for a new size, as the shell draws it again. Everything else has to stay.
    func resizeAndRunACommand() async throws {
        let rows = pane.session.display.scroll.visible
        resize(to: NSSize(width: 700, height: 420))
        try await wait { pane.session.display.scroll.visible != rows }
        let count = finishedCommands
        type("echo resized")
        press(.return)
        try await wait { finishedCommands > count && pane.session.text.contains("\nresized\n") }
    }

    func wait(seconds: Double = 30, at place: Int = #line, for condition: () -> Bool) async throws {
        let isMet = try await comesTrue(within: .seconds(seconds), every: .milliseconds(20)) {
            if phases.last != .some(pane.agent?.phase) { phases.append(pane.agent?.phase) }
            return condition()
        }
        if isMet { return }
        throw Timeout(description: """
        still waiting in line \(place)
        phases: \(phases)
        title: \(pane.title)
        line: \(pane.shell.line), menu: \(pane.shell.menu.completions.map(\.label)), question: \(pane.shell.question.state)
        told by the shell: \(relay.heard.suffix(12)), at the prompt: \(pane.shell.isAtPrompt)
        screen:
        \(pane.session.text.suffix(2000))
        """)
    }

    /// The frame Ghostty drew last, without a screen recording.
    func picture() throws -> NSBitmapImageRep {
        let layers = [pane.session.view.layer].compactMap { $0 } + (pane.session.view.layer?.sublayers ?? [])
        for layer in layers {
            guard let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == IOSurfaceGetTypeID() else {
                continue
            }
            let image = CIImage(ioSurface: unsafeDowncast(contents as AnyObject, to: IOSurface.self))
            guard let drawn = CIContext().createCGImage(image, from: image.extent) else { continue }
            return NSBitmapImageRep(cgImage: drawn)
        }
        throw Timeout(description: "nothing drawn yet, layer: \(layers)")
    }

    func savePicture(to url: URL) throws {
        try picture().representation(using: .png, properties: [:])?.write(to: url)
    }

    private func send(_ text: String, plain: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: plain, isARepeat: false, keyCode: keyCode
            ) else { continue }
            let view = pane.session.view
            if type == .keyDown { view.keyDown(with: event) } else { view.keyUp(with: event) }
        }
    }

    private final class Relay {
        var store: WorkspaceStore?
        /// The kinds of messages from the shells, the last one at the end.
        var heard: [String] = []
    }
}

extension NSBitmapImageRep {
    /// The color at a relative position, from 0 to 1.
    func colorAt(x: Double, y: Double) -> NSColor? {
        colorAt(x: Int(Double(pixelsWide) * x), y: Int(Double(pixelsHigh) * y))
    }
}

/// Where the characters of the tests sit on a German Mac keyboard.
private enum GermanKeyboard {
    struct Stroke {
        let plain: String
        let keyCode: UInt16
        let modifiers: NSEvent.ModifierFlags
    }

    private static let special: [Character: (String, UInt16, NSEvent.ModifierFlags)] = [
        "@": ("l", 37, .option), "[": ("5", 23, .option), "]": ("6", 22, .option),
        "{": ("8", 28, .option), "}": ("9", 25, .option), "|": ("7", 26, .option),
        "\\": ("7", 26, [.option, .shift]), "~": ("n", 45, .option), "€": ("e", 14, .option),
        "ü": ("ü", 33, []), "ö": ("ö", 41, []), "ä": ("ä", 39, []), "ß": ("ß", 27, []),
        "Ü": ("Ü", 33, .shift), "z": ("z", 16, []), "y": ("y", 6, []), " ": (" ", 49, []),
    ]

    static func stroke(for character: Character) -> Stroke {
        if let (plain, keyCode, modifiers) = special[character] {
            return Stroke(plain: plain, keyCode: keyCode, modifiers: modifiers)
        }
        return Stroke(plain: String(character), keyCode: 0, modifiers: character.isUppercase ? .shift : [])
    }
}
