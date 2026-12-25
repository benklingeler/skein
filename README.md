<img src="docs/icon.png" width="96" alt="">

# Skein

A native Mac terminal with two workspaces that shows in its sidebar what Claude Code is doing in every pane: working, waiting for you, finished or failed. Ghostty's engine draws the terminals.

You need macOS 15 or later and Xcode.

```bash
scripts/bundle.sh
```

```bash
open build/Skein.app
```

## Keys

| Key | Action |
| --- | --- |
| Cmd+T | New tab, in the folder of the current terminal |
| Cmd+1 to Cmd+9 | Go to the terminal with that number in the sidebar |
| Ctrl+Tab, Ctrl+Shift+Tab | Next, previous terminal |
| Opt+Cmd+1, Opt+Cmd+2 | Switch workspace |
| Cmd+O | Open a file in a new tab |
| Cmd+W | Close the terminal |
| Cmd+D, Shift+Cmd+D | Split right, split down |
| Opt+Cmd+arrows | Move between the halves of a split |
| Cmd+K | Clear |
| Cmd+Plus, Cmd+Minus, Cmd+0 | Font size |
| Ctrl+Cmd+S | Fold the sidebar into a narrow rail, or unfold it |

Right-click a workspace to rename it or choose its folder. Its first terminal starts there.

In a window narrower than 820 points the sidebar folds by itself. Halves of a split that get too narrow go on top of each other, and when they do not fit at all, only the focused one shows. [BRAND.md](BRAND.md) holds the name, mark, colors and layout rules.

## Files

Cmd+click a path in a terminal to open the file in a new tab, at the line if the path ends in one, such as `src/main.swift:12`. In programs that handle the mouse themselves, such as Claude Code in full screen, it is Shift+Cmd+click. Files open in `$VISUAL`, `$EDITOR` or vim, in this order. Pictures, PDFs, audio and video open in their default app.

## After a restart

Tabs, splits, folders and Claude sessions come back. A Claude session shows as "Paused" and continues with `claude --resume` when you open its tab, so many sessions do not start at once. Options from the first start, such as `--model`, are not passed again. Other programs and the scrollback are not restored.

## How the Claude status works

Each pane starts zsh with a `claude` function that adds `--settings <file>`. The file holds extra hooks that report to the app on `127.0.0.1` with a token per app start. They run next to your own hooks, and `~/.claude/settings.json` is not changed. The function covers `claude` typed in zsh, not calls by full path or from scripts.

The app writes this file, its zsh startup file and the saved workspaces to `~/Library/Application Support/dev.local.terminal-prototype/`.

Hooks are silent between your approval of a tool and the end of that tool. In that gap the spinner in Claude's window title switches the status back to working.

## Limits of the prototype

- There are always exactly two workspaces.
- Closing a pane asks first only while Claude is busy, not for other running commands.

## Tests

```bash
scripts/test.sh
```

Two suites run only when asked: `LiveClaudeTests` starts short Haiku sessions with your account, `WindowPictureTests` saves pictures of every sidebar state. The first lines of each file show the command.

`Sources/TerminalPrototype/Engine` is the only code that uses the engine package, [libghostty-spm](https://github.com/Lakr233/libghostty-spm), which is pinned to an exact version.
