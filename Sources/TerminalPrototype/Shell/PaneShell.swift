import AppKit
import Observation

/// What all terminals share about commands.
final class ShellServices {
    let settings: AppSettings
    let history: CommandHistory
    let snippets: SnippetStore
    let layouts: LayoutStore
    /// Nil where nothing is kept.
    let output: SavedOutput?
    let git: GitService
    let unknownPrograms: UnknownPrograms
    /// Where the shells find programs. The app itself starts without the PATH of the user.
    private(set) var path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"

    init(
        settings: AppSettings = AppSettings(), history: CommandHistory = CommandHistory(),
        snippets: SnippetStore = SnippetStore(), layouts: LayoutStore = LayoutStore(), output: SavedOutput? = nil,
        git: GitService? = nil
    ) {
        self.layouts = layouts
        self.output = output
        self.git = git ?? GitService(settings: settings)
        self.settings = settings
        self.history = history
        self.snippets = snippets
        unknownPrograms = UnknownPrograms(history: history)
    }

    /// The command line agent that writes commands, if there is one.
    var assistant: (assistant: CommandAssistant, program: URL)? {
        CommandAssistant.find(settings.assistant, in: path)
    }

    /// "keys" is where programs reach the agent with the SSH keys.
    func shellStarted(path: String, history file: String, keys: String? = nil) {
        if !path.isEmpty { self.path = path }
        git.shellStarted(path: self.path, keys: keys)
        Task { await history.readShellHistory(at: file) }
    }
}

/// The shell in one terminal: the line at its prompt, the menu of completions and the command that runs.
@Observable
final class PaneShell {
    struct RunningCommand: Equatable {
        let command: String
        /// The last line of the prompt, to find the command in the output again.
        let prompt: String
        let start: Date
    }

    let menu: CompletionMenu
    let question: CommandQuestion
    /// Whether the shell waits for a command.
    private(set) var isAtPrompt = false
    /// Whether the app can also change the line at the prompt, which the bash of macOS does not allow.
    var takesLines: Bool { isAtPrompt && editsLines }
    private var editsLines = false
    private(set) var running: RunningCommand?
    private(set) var last: (command: RunningCommand, record: CommandRecord)?

    /// The first lines of the commands that ran here, and what stood in front of them.
    private(set) var commands: Set<String> = []
    private(set) var prompts: Set<String> = []
    /// How they ended, under their first lines and the oldest first.
    private var records: [String: [CommandRecord]] = [:]
    @ObservationIgnored private(set) var line = ""
    @ObservationIgnored private let services: ShellServices
    @ObservationIgnored private let door: ShellDoor
    /// What waits for the shell to tell its line.
    @ObservationIgnored private var onLine: (() -> Void)?
    @ObservationIgnored private let readScreen: () -> String
    @ObservationIgnored private var outputToFix: String?
    /// In the vi mode of the shell, Escape is also the key to its commands.
    @ObservationIgnored private var usesVi = false
    /// Whether a line that starts with # can be a comment. Otherwise it is always a question.
    @ObservationIgnored private var hasComments = false

    init(services: ShellServices, readScreen: @escaping () -> String = { "" }, send: @escaping (String) -> Void) {
        self.services = services
        self.readScreen = readScreen
        let door = ShellDoor(send: send)
        self.door = door
        menu = CompletionMenu(edit: door.edit, uses: { [history = services.history] in history.uses(of: $0) })
        question = CommandQuestion(services: services, edit: door.edit)
        menu.completeUnknown = { [services] in
            await services.unknownPrograms.completions(for: $0, path: services.path)
        }
    }

    convenience init(services: ShellServices, session: TerminalSession) {
        self.init(services: services, readScreen: { [weak session] in session?.text ?? "" }) { [weak session] in
            session?.send($0)
        }
    }

    func edit(_ edit: ShellEdit) {
        door.edit(edit)
    }

    /// Returns what the shell has to do with the line that it told, if it waits for an answer.
    @discardableResult
    func received(_ message: ShellMessage) -> String {
        switch message {
        case let .shell(path, history, keys):
            services.shellStarted(path: path, history: history, keys: keys)
        case let .prompt(id, isVi, hasComments, shell):
            usesVi = isVi
            self.hasComments = hasComments
            isAtPrompt = true
            editsLines = true
            onLine = nil
            door.lineStarted(in: shell)
            let line = ShellLine(id: id, text: "", cursor: 0)
            menu.lineStarted(line)
            changeLine(line)
        case .waiting:
            isAtPrompt = true
            editsLines = false
        case let .line(line):
            menu.lineChanged(to: line)
            changeLine(line)
            let action = onLine
            onLine = nil
            action?()
            return door.takeEdits(for: line)
        case let .matches(matches):
            menu.found(matches)
        case let .ask(line, text, environment):
            menu.close()
            ask(text, line: line, environment: environment)
        case .accepted:
            isAtPrompt = false
            lineAccepted()
        case let .started(command, prompt):
            isAtPrompt = false
            door.commandStarted()
            running = RunningCommand(command: command, prompt: prompt, start: .now)
            if let first = Self.firstLine(of: command) { commands.insert(first) }
            prompts.insert(prompt.withoutEscapes.trimmingCharacters(in: .whitespaces))
        case let .finished(record):
            if let running { last = (running, record) }
            running = nil
            if let first = Self.firstLine(of: record.command) { records[first, default: []].append(record) }
            services.history.add(record)
        }
        return ""
    }

    private static func firstLine(of command: String) -> String? {
        command.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// How a command ended that ran here, by its first line and how often it ran again after that. Nil while it runs.
    func record(of command: String, runsAfter: Int) -> CommandRecord? {
        guard let records = records[command] else { return nil }
        let isRunning = running.flatMap { Self.firstLine(of: $0.command) } == command
        let index = records.count - 1 - runsAfter + (isRunning ? 1 : 0)
        return records.indices.contains(index) ? records[index] : nil
    }

    private func lineAccepted() {
        menu.lineAccepted()
        question.close()
    }

    private func changeLine(_ line: ShellLine) {
        self.line = line.text
        question.lineChanged(to: line)
    }

    // MARK: - Questions

    /// Whether the last command failed and the shell waits, so that the app or an assistant can look at it.
    var canFix: Bool {
        guard takesLines, let last, !last.record.command.isEmpty else { return false }
        return last.record.exitCode != 0 && services.assistant != nil || correction(from: lastOutput) != nil
    }

    /// The last command with the right name of its program, if only that was wrong.
    private func correction(from output: @autoclosure () -> String?) -> Suggestion? {
        guard let record = last?.record,
              MistypedProgram.canExplain(status: record.exitCode, of: record.command) else { return nil }
        return MistypedProgram.correction(
            of: record.command, output: output(), path: services.path, used: services.history.workingPrograms,
            uses: services.history.uses
        )
    }

    var canAsk: Bool { takesLines && services.assistant != nil }

    /// Turns the line into the start of a question. The user goes on typing.
    func startQuestion() {
        guard door.shell.watchesItsLine else {
            // What the app knows of the line can be older than the last key.
            onLine = { [weak self] in self?.makeQuestion() }
            return door.ring()
        }
        makeQuestion()
    }

    private func makeQuestion() {
        guard CommandQuestion.question(in: line) == nil else { return }
        edit(.set("# " + line))
    }

    func fixLast() {
        guard canFix else { return }
        // While bash answers, its prompt is not on the screen, and the output cannot be told from it.
        outputToFix = lastOutput
        edit(.ask(fix: true))
    }

    private func ask(_ text: String?, line: Int, environment: [String: String]) {
        let context = QuestionContext(shell: door.shell, folder: environment["PWD"] ?? NSHomeDirectory())
        if let text {
            question.ask(context.question(text), line: line, environment: environment)
        } else if let correction = correction(from: outputToFix) {
            question.answer(correction, line: line)
        } else if let last {
            question.ask(context.fix(last.record, output: outputToFix), line: line, environment: environment)
        }
    }

    /// What the last command printed, as far as the terminal still has it.
    var lastOutput: String? {
        guard let last, !last.record.command.isEmpty else { return nil }
        return CommandOutput.last(
            in: readScreen(), prompt: last.command.prompt, command: last.record.command, isAtPrompt: isAtPrompt
        )
    }

    // MARK: - Keys

    /// Whether the app took a key before the terminal gets it.
    func handle(_ event: NSEvent) -> Bool {
        if takes(event) { return true }
        let effect = ShellDoor.Effect(event, isVi: usesVi, optionTypes: services.settings.optionKey == .characters)
        if door.isOpen, effect == .leaves { lineAccepted() }
        door.pressed(effect)
        return false
    }

    /// A click moves the cursor in the line and a paste adds to it, both without a key that the app sees.
    func changesWithoutKey() {
        guard takesLines else { return }
        menu.close()
        door.pressed(.changes)
    }

    private func takes(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key: CompletionMenu.Key? = switch (event.keyCode, modifiers) {
        case (48, []): .tab
        case (48, .shift): .backTab
        case (126, []): .up
        case (125, []): .down
        case (36, []), (76, []): .accept
        case (53, []): .escape
        default: nil
        }
        guard menu.isOpen else { return handleForQuestion(key) }
        guard let key else {
            menu.passed()
            return false
        }
        let isTaken = menu.handle(key)
        if key == .escape, usesVi { return false }
        return isTaken
    }

    private func handleForQuestion(_ key: CompletionMenu.Key?) -> Bool {
        switch (key, question.state) {
        case (.escape, _):
            return question.escape() && !usesVi
        case (.accept, .offered) where !hasComments && CommandQuestion.question(in: line) != "":
            // The shell would only say that there is no command "#".
            edit(.ask(fix: false))
            return true
        default:
            return false
        }
    }
}
