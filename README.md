<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/banner-dark.svg">
  <img src="docs/banner-light.svg" width="100%" alt="">
</picture>

# Skein

A Mac terminal that shows which coding agent needs you. Its sidebar tells you what Claude Code, Gemini CLI and others are doing in every pane: working, waiting for you, finished or failed.

It is a native app in Swift, and [Ghostty](https://ghostty.org)'s engine draws the terminals. [skein.synode.dev](https://skein.synode.dev) shows it in motion.

**Status:** Active. The first version came out in December 2026, so keys, settings and saved layouts can still change from one version to the next. The [changelog](CHANGELOG.md) names what is new.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="site/images/window-dark.png">
  <img src="site/images/window-light.png" alt="The Skein window. The sidebar lists eleven terminals in three workspaces. One of them is marked in coral and asks: Allow Bash?">
</picture>

- **One line per session.** A row shows the current step of the task list, the question or the error. Coral only ever means that you are needed.
- **Notifications that lead back.** They show the command an agent wants to run, its question or the first line of its answer. A click opens that terminal, and Shift+Cmd+U goes from one to the next.
- **What runs in there.** Rest the pointer on a terminal for its CPU share, memory, programs, open ports and Git branch.
- **Completions from your own shell.** A menu under the line shows what your zsh, fish or bash 5 knows: options with their meaning, files, branches. Earlier commands show in gray while you type.
- **Commands from your own agent.** Type `# find large files` and press Tab. Claude, Codex, Gemini or Ollama on your Mac writes the command, and you decide whether to run it.
- **Git beside the work.** The bar at the bottom shows the branch, the changes and the next step, such as Push 2. A click opens files, branches and history. New repositories go to GitHub or GitLab in one step, into the group where the ones beside them are.
- **One search for everything.** Shift+Cmd+P finds commands and terminals, and there is one each for the history, your snippets and the output of all terminals.
- **Layouts.** Save a workspace with its tabs, splits and commands, and open it again with everything running.
- **Sessions survive a restart.** Windows, tabs, splits, folders, agent sessions and the last output come back. A session continues when you open its tab.
- **Workspaces with the icon of their project**, with tabs and splits that adapt to the width of the window, down to a narrow rail. A workspace can move to a window of its own while its terminals go on.

## Install

With [Homebrew](https://brew.sh), on macOS 15 or later:

```bash
brew install benklingeler/tap/skein
skein
```

This installs the finished app, for Apple silicon and Intel. `brew upgrade skein` gets a new version; quit Skein before. There is no DMG yet, because macOS blocks an app from a website until Apple has checked it, and that needs a paid developer account.

In Skein, choose **Install sk and Agent Hooks** in the Skein menu. This connects your [agents](#agents) and links the `sk` command into `~/.local/bin`. Claude Code works in a Skein terminal without it.

### Remove it

Run `sk uninstall` while the app is still there, because the command is part of it. If you entered a token for GitHub or GitLab, remove that account in the settings, which takes the token out of the keychain. Then quit Skein:

```bash
brew uninstall skein
```

Your workspaces and history stay in `~/Library/Application Support/dev.synode.skein` until you delete that folder. [Files](docs/agents.md#files) says what is in it.

### Build it yourself

You need Xcode 26 or later.

```bash
git clone https://github.com/benklingeler/skein.git
cd skein
scripts/bundle.sh
open build/Skein.app
```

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

Tabs open in the current workspace. A folder with the name of a command opens with `sk ./status`. [Other apps](docs/using-skein.md#from-other-apps) can open folders and ssh links in Skein too, and keys of your choice show and hide it.

Two more commands work only inside a Skein terminal, for your scripts and for agents:

| Command | Action |
| --- | --- |
| `sk status <text>` | Show what runs here in the sidebar, until the command or the agent's turn ends |
| `sk status --clear` | Remove that text |
| `sk notify <text>` | Send a notification that leads to this terminal |

## Keys

The Shortcuts page of the settings changes most of these.

| Key | Action |
| --- | --- |
| Tab | Open the completions, or let an agent answer a line that starts with # |
| Shift+Cmd+P | Search commands and terminals |
| Shift+Cmd+H | Search the history |
| Shift+Cmd+S | Search snippets |
| Shift+Cmd+F | Find in all terminals |
| Shift+Cmd+E | Pick a file, web address or commit from the output |
| Cmd+I, Shift+Cmd+I | Let an agent write a command, fix the last one |
| Cmd+Up, Cmd+Down | Previous, next command in the output |
| Cmd+PageUp, Cmd+PageDown | Scroll by a page |
| Cmd+Home, Cmd+End | Scroll to the start, to the end |
| Shift+Cmd+C | Copy the output of the last command |
| Cmd+S | Save the output to a file |
| Shift+Cmd+U | Next terminal where an agent waits, failed or finished since you last looked |
| Cmd+1 to Cmd+9 | Go to the terminal with that number in the sidebar |
| Opt+Cmd+1 to Opt+Cmd+9 | Switch workspace |
| Ctrl+Tab, Ctrl+Shift+Tab | Next, previous terminal |
| Cmd+T | New tab, in the folder of the current terminal |
| Cmd+N | New workspace for the folder of the current terminal |
| Shift+Cmd+N, Shift+Cmd+W | New window for that folder, close the window |
| Cmd+W, Shift+Cmd+T | Close the terminal, open the last closed one again |
| Shift+Cmd+R | Name the terminal |
| Shift+Cmd+Up, Shift+Cmd+Down | Move the tab |
| Cmd+D, Shift+Cmd+D | Split right, split down |
| Opt+Cmd+arrows | Move between the halves of a split |
| Ctrl+Cmd+arrows | Move the divider |
| Shift+Cmd+Return | Show one half alone, and all again |
| Opt+Cmd+I | Type in all halves at once |
| Ctrl+Cmd+0 | Even out the splits. A double-click on a gap halves that one |
| Cmd+F | Find in the terminal and its scrollback |
| Cmd+G, Shift+Cmd+G | Next, previous match |
| Cmd+E | Search for the selected text |
| Cmd+O | Open a file in a new tab |
| Ctrl+Cmd+G, Ctrl+Cmd+B | Changes and commits, branches |
| Ctrl+Cmd+Y | Next step in the repository: pull, push, publish |
| Ctrl+Cmd+R, Shift+Cmd+O | All repositories on this Mac, search them |
| Cmd+/ | Hide or show the bar at the bottom |
| Cmd+K | Clear |
| Opt+Cmd+R | Reset a terminal that a program left in a mess |
| Ctrl+Cmd+S | Fold the sidebar into a narrow rail, or unfold it |
| Cmd+Plus, Cmd+Minus, Cmd+0 | Font size |
| Opt+Left, Opt+Right | Move by word |
| Cmd+Left, Cmd+Right | Start, end of the line |
| Opt+Backspace, Cmd+Backspace | Delete the word, the line up to the cursor |

[Using Skein](docs/using-skein.md) covers the rest: workspaces, completions, questions, search, splits, the card on hover, Git, accounts on GitHub and GitLab, notifications, files, other apps, closing and restarts.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to build, test and draw the pictures, and [RUNBOOK.md](RUNBOOK.md) how a release is made. [BRAND.md](BRAND.md) holds the name, mark, colors and layout rules. The [Code of Conduct](CODE_OF_CONDUCT.md) applies to everyone here. Problems and ideas go into the [issues](https://github.com/benklingeler/skein/issues).

## License

Skein is under the [MIT License](LICENSE). Two parts have licenses of their own: the status icons are [Solar](https://www.figma.com/community/file/1166831539721848736) by 480 Design under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and the fonts in `site/fonts` are under the SIL Open Font License, with the texts beside them. The marks of GitHub, GitLab and Bitbucket come from [Simple Icons](https://simpleicons.org) and belong to these companies.

Skein is not made by Anthropic, Google, OpenAI, GitHub, GitLab or the Ghostty project.
