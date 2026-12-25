# Terminal Prototype

A native Mac terminal with two workspaces that shows in its sidebar what Claude Code is doing in every pane: working, waiting for you, finished or failed. Ghostty's engine draws the terminals.

You need macOS 15 or later and Xcode.

```bash
scripts/bundle.sh
```

```bash
open "build/Terminal Prototype.app"
```

## Keys

| Key | Action |
| --- | --- |
| Cmd+D, Shift+Cmd+D | Split right, split down |
| Cmd+W | Close the terminal |
| Cmd+1, Cmd+2 | Switch workspace |
| Opt+Cmd+arrows | Move between terminals |
| Cmd+K | Clear |
| Cmd+Plus, Cmd+Minus, Cmd+0 | Font size |
| Ctrl+Cmd+S | Show or hide the sidebar |

Right-click a workspace to rename it or choose its folder. New terminals start in the folder of the focused terminal; the first one starts in the workspace folder.

## How the Claude status works

Each pane starts zsh with a `claude` function that adds `--settings <file>`. The file holds extra hooks that report to the app on `127.0.0.1` with a token per app start. They run next to your own hooks, and `~/.claude/settings.json` is not changed. The function covers `claude` typed in zsh, not calls by full path or from scripts.

The app writes this file and its zsh startup file to `~/Library/Application Support/dev.local.terminal-prototype/`.

Hooks are silent between your approval of a tool and the end of that tool. In that gap the spinner in Claude's window title switches the status back to working.

## Limits of the prototype

- Open terminals are not restored after a restart. Workspace names and folders are.
- Closing a pane asks first only while Claude is busy, not for other running commands.

## Tests

```bash
scripts/test.sh
```

Two suites run only when asked: `LiveClaudeTests` starts short Haiku sessions with your account, `WindowPictureTests` saves pictures of every sidebar state. The first lines of each file show the command.

`Sources/TerminalPrototype/Engine` is the only code that uses the engine package, [libghostty-spm](https://github.com/Lakr233/libghostty-spm), which is pinned to an exact version.
