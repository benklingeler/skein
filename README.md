<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/banner-dark.svg">
  <img src="docs/banner-light.svg" width="100%" alt="">
</picture>

# Skein

A Mac terminal that shows which coding agent needs you. Its sidebar tells you what Claude Code, Gemini CLI and others are doing in every pane: working, waiting for you, finished or failed.

It is a native app in Swift, and [Ghostty](https://ghostty.org)'s engine draws the terminals. [skein.synode.dev](https://skein.synode.dev) shows it in motion.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="site/images/window-dark.png">
  <img src="site/images/window-light.png" alt="The Skein window. The sidebar lists eleven terminals in three workspaces. One of them is marked in coral and asks: Allow Bash?">
</picture>

- **One line per session.** A row shows the current step of the task list, the question or the error. Coral only ever means that you are needed.
- **Notifications that lead back.** They show the command an agent wants to run, its question or the first line of its answer. A click opens that terminal, and Shift+Cmd+U goes from one to the next.
- **What runs in there.** Rest the pointer on a terminal for its CPU share, memory, programs, open ports and Git branch.
- **Sessions survive a restart.** Tabs, splits, folders and agent sessions come back. A session continues when you open its tab.
- **Workspaces with the icon of their project**, with tabs and splits that adapt to the width of the window, down to a narrow rail.

## Install

There is no download yet. You need macOS 15 or later and Xcode 26 or later.

```bash
git clone https://github.com/benklingeler/skein.git
cd skein
scripts/bundle.sh
open build/Skein.app
```

Then choose **Install sk and Agent Hooks** in the Skein menu. This connects your [agents](#agents) and links the `sk` command into `~/.local/bin`. Claude Code works in a Skein terminal without it.

## Agents

| Agent | Tested with |
| --- | --- |
| Claude Code | 2.1.358 |
| Gemini CLI | 0.46.0 |
| Codex | Not yet, written after the source of 0.180.0 |
| Copilot CLI | Not yet, written after the documentation of 1.0.129 |

`sk install` does the same as the menu item. `sk install gemini` connects only that agent, and `sk uninstall` takes everything out again, or only what you name. [Agents](docs/agents.md) says what each one changes on your Mac and how the status works.

## Open it from anywhere

`sk` starts Skein if needed and brings it to the front.

| Command | Action |
| --- | --- |
| `sk` | New tab in this folder |
| `sk <folder>` | New tab in that folder |
| `sk <file>[:line]` | Open the file in a new tab |
| `sk -w [folder]` | New workspace for this or that folder |
| `sk -w -n <name>` | New workspace with a name of its own |

Tabs open in the current workspace. A folder with the name of a command opens with `sk ./status`.

Two more commands work only inside a Skein terminal, for your scripts and for agents:

| Command | Action |
| --- | --- |
| `sk status <text>` | Show what runs here in the sidebar, until the command or the agent's turn ends |
| `sk status --clear` | Remove that text |
| `sk notify <text>` | Send a notification that leads to this terminal |

## Keys

| Key | Action |
| --- | --- |
| Shift+Cmd+U | Next terminal where an agent waits, failed or finished since you last looked |
| Cmd+1 to Cmd+9 | Go to the terminal with that number in the sidebar |
| Opt+Cmd+1 to Opt+Cmd+9 | Switch workspace |
| Ctrl+Tab, Ctrl+Shift+Tab | Next, previous terminal |
| Cmd+T | New tab, in the folder of the current terminal |
| Cmd+N | New workspace for the folder of the current terminal |
| Cmd+W | Close the terminal |
| Cmd+D, Shift+Cmd+D | Split right, split down |
| Opt+Cmd+arrows | Move between the halves of a split |
| Ctrl+Cmd+0 | Even out the splits. A double-click on a gap halves that one |
| Cmd+F | Find in the terminal and its scrollback |
| Cmd+G, Shift+Cmd+G | Next, previous match |
| Cmd+O | Open a file in a new tab |
| Cmd+K | Clear |
| Ctrl+Cmd+S | Fold the sidebar into a narrow rail, or unfold it |
| Cmd+Plus, Cmd+Minus, Cmd+0 | Font size |
| Opt+Left, Opt+Right | Move by word |
| Cmd+Left, Cmd+Right | Start, end of the line |
| Opt+Backspace, Cmd+Backspace | Delete the word, the line up to the cursor |

[Using Skein](docs/using-skein.md) covers the rest: workspaces, the card on hover, notifications, files, closing and restarts.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to build, test and draw the pictures. [BRAND.md](BRAND.md) holds the name, mark, colors and layout rules. Problems and ideas go into the [issues](https://github.com/benklingeler/skein/issues).

## License

Skein is under the [MIT License](LICENSE). Two parts have licenses of their own: the status icons are [Solar](https://www.figma.com/community/file/1166831539721848736) by 480 Design under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and the fonts in `site/fonts` are under the SIL Open Font License, with the texts beside them.

Skein is not made by Anthropic, Google, OpenAI, GitHub or the Ghostty project.
