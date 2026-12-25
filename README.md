<img src="docs/icon.png" width="96" alt="">

# Skein

A native Mac terminal with workspaces that shows in its sidebar what Claude Code is doing in every pane: working, waiting for you, finished or failed. Ghostty's engine draws the terminals.

You need macOS 15 or later and Xcode.

```bash
scripts/bundle.sh
```

```bash
open build/Skein.app
```

## Open from other terminals

`scripts/install-sk.sh` links the `sk` command into `~/.local/bin`. It starts Skein if needed and brings it to the front.

| Command | Action |
| --- | --- |
| `sk` | New tab in this folder |
| `sk <folder>` | New tab in that folder |
| `sk <file>[:line]` | Open the file in a new tab |
| `sk -w [folder]` | New workspace for this or that folder |
| `sk -w -n <name>` | New workspace with a name of its own |

Tabs open in the current workspace.

## Keys

| Key | Action |
| --- | --- |
| Cmd+T | New tab, in the folder of the current terminal |
| Cmd+N | New workspace for the folder of the current terminal |
| Cmd+1 to Cmd+9 | Go to the terminal with that number in the sidebar |
| Ctrl+Tab, Ctrl+Shift+Tab | Next, previous terminal |
| Shift+Cmd+U | Next terminal where Claude waits, failed or finished since you last looked |
| Opt+Cmd+1 to Opt+Cmd+9 | Switch workspace |
| Cmd+O | Open a file in a new tab |
| Cmd+W | Close the terminal |
| Cmd+D, Shift+Cmd+D | Split right, split down |
| Opt+Cmd+arrows | Move between the halves of a split |
| Opt+Left, Opt+Right | Move by word |
| Cmd+Left, Cmd+Right | Start, end of the line |
| Opt+Backspace, Cmd+Backspace | Delete the word, the line up to the cursor |
| Cmd+K | Clear |
| Cmd+Plus, Cmd+Minus, Cmd+0 | Font size |
| Ctrl+Cmd+S | Fold the sidebar into a narrow rail, or unfold it |

Double-click a workspace to rename it. Right-click it to choose its folder or close it. Its first terminal starts in that folder.

Rest the pointer on a terminal or workspace in the sidebar to see its CPU share, memory, programs, open ports and Git branch. A click on a port opens it in the browser. CPU is in percent of one core, as in Activity Monitor. The numbers are read only while the card is open. They include everything started from the terminal, except programs of other users, such as commands under `sudo`, and programs that detached themselves.

In a window narrower than 820 points the sidebar folds by itself. Halves of a split that get too narrow go on top of each other, and when they do not fit at all, only the focused one shows. [BRAND.md](BRAND.md) holds the name, mark, colors and layout rules.

## Notifications

While Skein is not in front, a notification tells you when Claude waits for you, fails or finishes. A click on it opens that terminal. Requests that are answered within a second stay silent, and only waiting and failed sessions play a sound. The number in the Dock counts the terminals where Claude waits or has news.

Other programs can notify too, with the escape sequences OSC 9 and OSC 777. A bell makes the Dock icon bounce once.

macOS asks for permission when the first Claude session starts. Sounds and banners can be changed in System Settings, Notifications, Skein.

## Closing

Closing a terminal or quitting asks first while Claude is busy, a program runs in the foreground, or a program in the background listens on a port. Other background jobs end without a question.

## Files

Cmd+click a path in a terminal to open the file in a new tab, at the line if the path ends in one, such as `src/main.swift:12`. In programs that handle the mouse themselves, such as Claude Code in full screen, it is Shift+Cmd+click. Files open in `$VISUAL`, `$EDITOR` or vim, in this order. Pictures, PDFs, audio and video open in their default app.

## After a restart

Tabs, splits, folders and Claude sessions come back. A Claude session shows as "Paused" and continues with `claude --resume` when you open its tab, so many sessions do not start at once. Options from the first start, such as `--model`, are not passed again. Other programs and the scrollback are not restored.

If the file with the saved workspaces cannot be read, Skein says so, keeps it under a new name and starts with new workspaces.

## How the Claude status works

Each pane starts zsh with a `claude` function that adds `--settings <file>`. The file holds extra hooks that report to the app on `127.0.0.1` with a token per app start. They run next to your own hooks, and `~/.claude/settings.json` is not changed. The function covers `claude` typed in zsh, not calls by full path or from scripts.

The app writes this file, its zsh startup file and the saved workspaces to `~/Library/Application Support/dev.local.terminal-prototype/`.

Hooks are silent between your approval of a tool and the end of that tool. In that gap the spinner in Claude's window title switches the status back to working.

`sk` uses the same local server. The app leaves its port and token in `connection.json` in the folder above, readable only for you, and removes the file when it quits.

## Tests

```bash
scripts/test.sh
```

Two suites run only when asked: `LiveClaudeTests` starts short Haiku sessions with your account, `WindowPictureTests` saves pictures of every sidebar state. The first lines of each file show the command.

`Sources/TerminalPrototype/Engine` is the only code that uses the engine package, [libghostty-spm](https://github.com/Lakr233/libghostty-spm), which is pinned to an exact version.
