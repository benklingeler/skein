import Foundation
import SkeinLink

/// Connects the Claude Code sessions in the panes to the app, without touching the user's Claude settings:
/// a `claude` function in each pane's zsh passes a settings file with extra hooks for that session.
final class AgentIntegration {
    private enum Variable {
        static let pane = "TERMINAL_PANE"
        static let token = "TERMINAL_HOOK_TOKEN"
        static let settings = "TERMINAL_CLAUDE_SETTINGS"
        static let userZdotdir = "TERMINAL_USER_ZDOTDIR"
        static let resume = "TERMINAL_RESUME"
        static let file = "TERMINAL_FILE"
        static let line = "TERMINAL_LINE"
    }

    private let server: HookServer
    private let folder: URL

    private var port: UInt16 = 0

    init(
        folder: URL, open: @escaping HookServer.OpenHandler = { _ in }, handler: @escaping HookServer.Handler
    ) throws {
        self.folder = folder
        server = try HookServer(open: open, handler: handler)
    }

    /// Lets the sk command reach the app, once there is a window to open something in.
    func acceptCommands() throws {
        try Connection(port: port, token: server.token).write(to: folder)
    }

    private var settingsFile: URL { folder.appending(path: "claude-settings.json") }
    private var zshFolder: URL { folder.appending(path: "zsh") }

    func start() async throws {
        port = try await server.start()
        try FileManager.default.createDirectory(at: zshFolder, withIntermediateDirectories: true)
        try Self.claudeSettings(port: port).write(to: settingsFile, options: .atomic)
        try Data(Self.zshStartup.utf8).write(to: zshFolder.appending(path: ".zshenv"), options: .atomic)
    }

    func stop() {
        Connection.remove(from: folder)
        server.stop()
    }

    func environment(for pane: UUID, start: StartCommand? = nil) -> [String: String] {
        var environment = [
            Variable.pane: pane.uuidString,
            Variable.token: server.token,
            Variable.settings: settingsFile.path,
            "ZDOTDIR": zshFolder.path,
        ]
        environment[Variable.userZdotdir] = ProcessInfo.processInfo.environment["ZDOTDIR"]
        switch start {
        case let .resume(session):
            environment[Variable.resume] = session.uuidString.lowercased()
        case let .edit(file):
            environment[Variable.file] = file.path
            environment[Variable.line] = file.line.map(String.init)
        case nil:
            break
        }
        return environment
    }

    static func claudeSettings(port: UInt16) throws -> Data {
        let url = "http://127.0.0.1:\(port)/hook"
        let http: [String: Any] = [
            "type": "http",
            "url": url,
            "timeout": 2,
            "headers": [
                HookRequest.paneHeader: "$\(Variable.pane)",
                HookRequest.tokenHeader: "$\(Variable.token)",
            ],
            "allowedEnvVars": [Variable.pane, Variable.token],
        ]
        // Claude Code runs no HTTP hooks for SessionStart.
        let command: [String: Any] = [
            "type": "command",
            "timeout": 2,
            "command": "curl -s --max-time 1 -H \"\(HookRequest.paneHeader): $\(Variable.pane)\" "
                + "-H \"\(HookRequest.tokenHeader): $\(Variable.token)\" --data-binary @- \(url) || true",
        ]
        let hooks = Dictionary(uniqueKeysWithValues: HookEvent.Name.allCases.map { name in
            (name.rawValue, [["hooks": [name == .sessionStart ? command : http]]])
        })
        return try JSONSerialization.data(
            withJSONObject: ["hooks": hooks],
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    /// Runs Ghostty's startup file, which runs the user's own files, and defines the function after them.
    static let zshStartup = """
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
        function _terminal_define_claude {
            precmd_functions=(${precmd_functions:#_terminal_define_claude})
            builtin unfunction _terminal_define_claude
            function claude {
                if [[ -r "$\(Variable.settings)" && -z "${(M)@:#--settings*}" ]]; then
                    command claude --settings "$\(Variable.settings)" "$@"
                else
                    command claude "$@"
                fi
            }
        }
        typeset -ga precmd_functions
        precmd_functions+=(_terminal_define_claude)

        if [[ -n "$\(Variable.resume)$\(Variable.file)" ]]; then
            typeset -g _terminal_resume="$\(Variable.resume)"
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
                if [[ -n "$_terminal_resume" ]]; then
                    BUFFER="claude --resume $_terminal_resume"
                else
                    local editor="${VISUAL:-${EDITOR:-vim}}"
                    [[ "${${editor%% *}:t}" == (vi|vim|nvim|nano|emacs|less|micro) ]] || _terminal_line=
                    BUFFER="$editor ${_terminal_line:++$_terminal_line }${(q-)_terminal_file}"
                fi
                builtin unset _terminal_resume _terminal_file _terminal_line
                zle accept-line
            }
            precmd_functions+=(_terminal_prepare_start)
        fi
        builtin unset \(Variable.resume) \(Variable.file) \(Variable.line)
    fi

    """
}
