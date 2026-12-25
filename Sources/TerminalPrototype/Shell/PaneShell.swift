import AppKit
import Observation

/// What all terminals share about commands.
final class ShellServices {
    let settings: AppSettings
    let history: CommandHistory
    let unknownPrograms: UnknownPrograms
    /// Where the shells find programs. The app itself starts without the PATH of the user.
    private(set) var path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"

    init(settings: AppSettings = AppSettings(), history: CommandHistory = CommandHistory()) {
        self.settings = settings
        self.history = history
        unknownPrograms = UnknownPrograms(history: history)
    }

    func shellStarted(path: String, history file: String) {
        if !path.isEmpty { self.path = path }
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
    /// Whether the shell waits for a command.
    private(set) var isAtPrompt = false
    private(set) var running: RunningCommand?
    private(set) var last: (command: RunningCommand, record: CommandRecord)?

    @ObservationIgnored private let services: ShellServices
    @ObservationIgnored private let send: (String) -> Void
    /// In the vi mode of the shell, Escape is also the key to its commands.
    @ObservationIgnored private var usesVi = false

    init(services: ShellServices, send: @escaping (String) -> Void) {
        self.services = services
        self.send = send
        menu = CompletionMenu(edit: { send($0.keys) }, uses: { [history = services.history] in history.uses(of: $0) })
        menu.completeUnknown = { [services] in
            await services.unknownPrograms.completions(for: $0, path: services.path)
        }
    }

    func edit(_ edit: ShellEdit) {
        send(edit.keys)
    }

    func received(_ message: ShellMessage) {
        switch message {
        case let .shell(path, history):
            services.shellStarted(path: path, history: history)
        case let .prompt(_, isVi):
            usesVi = isVi
            isAtPrompt = true
            menu.lineStarted()
        case let .line(line):
            menu.lineChanged(to: line)
        case let .matches(matches):
            menu.found(matches)
        case .ask:
            break
        case .accepted:
            isAtPrompt = false
            menu.lineAccepted()
        case let .started(command, prompt):
            isAtPrompt = false
            running = RunningCommand(command: command, prompt: prompt, start: .now)
        case let .finished(record):
            if let running { last = (running, record) }
            running = nil
            services.history.add(record)
        }
    }

    /// Whether the menu took a key before the terminal gets it.
    func handle(_ event: NSEvent) -> Bool {
        guard menu.isOpen else { return false }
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
        guard let key else {
            menu.passed()
            return false
        }
        let isTaken = menu.handle(key)
        if key == .escape, usesVi { return false }
        return isTaken
    }
}
