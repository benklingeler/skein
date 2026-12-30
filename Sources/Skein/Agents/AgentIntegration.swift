import Foundation
import SkeinLink

/// Connects the agent sessions in the panes to the app. For Claude Code that needs no change to the user's settings:
/// a `claude` function in the shell of each pane passes the Skein plugin, whose hooks and skill talk to the app through sk.
/// The other agents cannot take a plugin per start and get theirs with "sk install".
final class AgentIntegration {
    private nonisolated enum Variable {
        static let plugin = "TERMINAL_CLAUDE_PLUGIN"
        static let sk = "TERMINAL_SK"
        static let userZdotdir = "TERMINAL_USER_ZDOTDIR"
        static let command = "TERMINAL_COMMAND"
        static let file = "TERMINAL_FILE"
        static let line = "TERMINAL_LINE"
        static let shell = "TERMINAL_SHELL"
        static let shellSettings = "TERMINAL_SHELL_SETTINGS"
        static let output = "TERMINAL_OUTPUT"
    }

    private let server: HookServer
    private let folder: URL
    private let plugin: URL?
    private let sk: URL?
    private let shellScript: URL?
    private let bashScript: URL?
    private let fishScript: URL?
    private let loginShell: String
    /// From the settings.
    private var chosenShell: String?

    private var port: UInt16 = 0

    init(
        folder: URL, plugin: URL? = bundledPlugin, sk: URL? = bundledCommand, shellScript: URL? = bundledShellScript,
        bashScript: URL? = bundledBashScript, fishScript: URL? = bundledFishScript,
        loginShell: String = UserShell.login,
        open: @escaping HookServer.OpenHandler = { _ in },
        message: @escaping HookServer.MessageHandler = { _, _ in },
        shell: @escaping HookServer.ShellHandler = { _, _ in "" }, handler: @escaping HookServer.Handler
    ) throws {
        self.folder = folder
        self.plugin = plugin
        self.sk = sk
        self.shellScript = shellScript
        self.bashScript = bashScript
        self.fishScript = fishScript
        self.loginShell = loginShell
        server = try HookServer(open: open, message: message, shell: shell, handler: handler)
    }

    private static var bundledPlugin: URL? { bundled("agents/claude/plugins/skein") }
    private static var bundledShellScript: URL? { bundled("shell/skein.zsh") }
    private static var bundledBashScript: URL? { bundled("shell/skein.bash") }
    private static var bundledFishScript: URL? { bundled("shell/skein.fish") }

    /// In the app, or in the repository after "swift run" there.
    private static func bundled(_ path: String) -> URL? {
        [Bundle.main.resourceURL.map(AppLink.lasting), URL(filePath: "Bundle")]
            .compactMap { $0?.appending(path: path) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static var bundledCommand: URL? {
        Bundle.main.executableURL.map(AppLink.lasting)?.deletingLastPathComponent().appending(path: "sk")
    }

    /// Lets the sk command reach the app, once there is a window to open something in.
    func acceptCommands() throws {
        try Connection(port: port, token: server.token).write(to: folder)
    }

    private var zshFolder: URL { folder.appending(path: "zsh") }

    func start() async throws {
        port = try await server.start()
        try FileManager.default.createDirectory(at: zshFolder, withIntermediateDirectories: true)
        try Data(Self.zshStartup.utf8).write(to: zshFolder.appending(path: ".zshenv"), options: .atomic)
    }

    private var shellSettings: URL { zshFolder.appending(path: "settings.zsh") }

    /// The open terminals read the settings again at their next prompt.
    func apply(_ settings: AppSettings) {
        chosenShell = settings.shell
        do {
            try Data(settings.shellScript.utf8).write(to: shellSettings, options: .atomic)
        } catch {
            NSLog("The settings for the shells could not be written: %@", error.localizedDescription)
        }
    }

    func stop() {
        Connection.remove(from: folder)
        server.stop()
    }

    /// What a terminal runs, or nil for the login shell as it is. bash and fish have no place for a startup file of the
    /// app, so the app names one.
    var command: String? {
        func quoted(_ text: String) -> String { "'\(text.replacing("'", with: "'\\''"))'" }
        // One that is gone would leave every new terminal empty.
        let userShell = chosenShell.flatMap { UserShell.isThere($0) ? $0 : nil } ?? loginShell
        switch (UserShell.name(of: userShell), bashScript, fishScript) {
        case ("bash", let script?, _):
            // Ghostty makes a login shell of the first program, and a login shell would ignore the file. The file
            // loads those of the user first.
            return "/usr/bin/env \(quoted(userShell)) --init-file \(quoted(script.path))"
        case ("fish", _, let script?):
            let path = script.path.replacing("\\", with: "\\\\").replacing("'", with: "\\'")
            return "/usr/bin/env \(quoted(userShell)) --login --init-command \(quoted("source '\(path)'"))"
        default:
            return userShell == loginShell ? nil : "/usr/bin/env \(quoted(userShell)) --login"
        }
    }

    func environment(for pane: UUID, start: StartCommand? = nil) -> [String: String] {
        var environment = [
            PaneLink.Variable.pane: pane.uuidString,
            PaneLink.Variable.token: server.token,
            PaneLink.Variable.address: "http://127.0.0.1:\(port)",
            "ZDOTDIR": zshFolder.path,
        ]
        environment[Variable.plugin] = plugin?.path
        environment[Variable.sk] = sk?.path
        environment[Variable.shell] = shellScript?.path
        environment[Variable.shellSettings] = shellSettings.path
        environment[Variable.output] = SavedOutput(in: folder).file(for: pane).path
        environment[Variable.userZdotdir] = ProcessInfo.processInfo.environment["ZDOTDIR"]
        switch start {
        case let .resume(session):
            environment[Variable.command] = session.agent.resumeCommand(for: session.id)
        case .install:
            // By its path, because "sk" can also be another program, such as the fuzzy finder skim.
            environment[Variable.command] = "\"$\(Variable.sk)\" install"
        case let .connect(address):
            environment[Variable.command] = address.command
        case let .run(path):
            environment[Variable.command] = "'\(path.replacing("'", with: "'\\''"))'"
        case let .command(command):
            environment[Variable.command] = command
        case let .edit(file):
            environment[Variable.file] = file.path
            environment[Variable.line] = file.line.map(String.init)
        case nil:
            break
        }
        return environment
    }

    /// Runs Ghostty's startup file, which runs the user's own files, and defines the functions after them.
    nonisolated static let zshStartup = """
    if [[ -n "${\(Variable.userZdotdir)+set}" ]]; then
        export ZDOTDIR="$\(Variable.userZdotdir)"
        export GHOSTTY_ZSH_ZDOTDIR="$ZDOTDIR"
        unset \(Variable.userZdotdir)
    else
        unset ZDOTDIR GHOSTTY_ZSH_ZDOTDIR
    fi

    if [[ -r "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/.zshenv" ]]; then
        builtin source -- "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/.zshenv"
    elif [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]]; then
        builtin source -- "${ZDOTDIR:-$HOME}/.zshenv"
    fi

    if [[ -o interactive ]]; then
        # Not for the shells that are started in this one.
        typeset -g _terminal_output="$\(Variable.output)"
        builtin unset \(Variable.output)
        # What the terminal showed before the restart.
        function _terminal_show_output {
            precmd_functions=(${precmd_functions:#_terminal_show_output})
            builtin unfunction _terminal_show_output
            if [[ -r "$_terminal_output" ]]; then
                builtin print -r -- "$(<"$_terminal_output")"
                zmodload -F zsh/files b:zf_rm && zf_rm -f -- "$_terminal_output"
            fi
            builtin unset _terminal_output
        }
        function _terminal_define_commands {
            precmd_functions=(${precmd_functions:#_terminal_define_commands})
            builtin unfunction _terminal_define_commands
            if [[ -x "$\(Variable.sk)" ]] && (( ! $+commands[sk] )); then
                path+=("${\(Variable.sk):h}")
            fi
            if (( $+commands[codex] )); then
                # The server that Codex keeps in the background has the environment of the terminal that started
                # it, so the hooks of every other terminal would report to that one.
                function codex {
                    local hooks="${CODEX_HOME:-$HOME/.codex}/hooks.json"
                    if [[ -r "$hooks" && "$(<"$hooks")" == *\(Variable.sk)* && " $* " != *" --remote"* &&
                        "$(command codex --help 2>/dev/null)" == *--no-daemon* ]]; then
                        command codex --no-daemon "$@"
                    else
                        command codex "$@"
                    fi
                }
            fi
            function claude {
                if [[ -d "$\(Variable.plugin)" ]]; then
                    command claude --plugin-dir "$\(Variable.plugin)" "$@"
                else
                    command claude "$@"
                fi
            }
            [[ ! -r "$\(Variable.shell)" ]] || builtin source -- "$\(Variable.shell)"
        }
        typeset -ga precmd_functions
        # First of all, as Ghostty marks the start of the prompt and clears everything after it for a new size.
        precmd_functions=(_terminal_show_output $precmd_functions _terminal_define_commands)

        if [[ -n "$\(Variable.command)$\(Variable.file)" ]]; then
            typeset -g _terminal_command="$\(Variable.command)"
            typeset -g _terminal_file="$\(Variable.file)"
            typeset -g _terminal_line="$\(Variable.line)"
            function _terminal_prepare_start {
                precmd_functions=(${precmd_functions:#_terminal_prepare_start})
                builtin unfunction _terminal_prepare_start
                autoload -Uz add-zle-hook-widget
                add-zle-hook-widget line-init _terminal_start
            }
            # Types the command at the first prompt, so it lands in the history like any other.
            function _terminal_start {
                add-zle-hook-widget -d line-init _terminal_start
                if [[ -n "$_terminal_command" ]]; then
                    BUFFER="$_terminal_command"
                else
                    local editor="${VISUAL:-${EDITOR:-vim}}"
                    [[ "${${editor%% *}:t}" == (vi|vim|nvim|nano|emacs|less|micro) ]] || _terminal_line=
                    BUFFER="$editor ${_terminal_line:++$_terminal_line }${(q-)_terminal_file}"
                fi
                builtin unset _terminal_command _terminal_file _terminal_line
                zle accept-line
            }
            precmd_functions+=(_terminal_prepare_start)
        fi
        builtin unset \(Variable.command) \(Variable.file) \(Variable.line)
    fi

    """
}
