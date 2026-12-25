<img src="docs/icon.png" width="96" alt="">

# Skein

A native Mac terminal with workspaces that shows in its sidebar what Claude Code, Gemini CLI and other coding agents are doing in every pane: working, waiting for you, finished or failed. Ghostty's engine draws the terminals.

You need macOS 15 or later and Xcode.

```bash
scripts/bundle.sh
```

```bash
open build/Skein.app
```

## Open from other terminals

```bash
build/Skein.app/Contents/MacOS/sk install
```

This links the `sk` command into `~/.local/bin` and connects your [coding agents](#agents). `sk` starts Skein if needed and brings it to the front.

| Command | Action |
| --- | --- |
| `sk` | New tab in this folder |
| `sk <folder>` | New tab in that folder |
| `sk <file>[:line]` | Open the file in a new tab |
| `sk -w [folder]` | New workspace for this or that folder |
| `sk -w -n <name>` | New workspace with a name of its own |

Tabs open in the current workspace.

Two more commands work only inside a Skein terminal, for your scripts and for agents:

| Command | Action |
| --- | --- |
| `sk status <text>` | Show what runs here in the sidebar, until the command or the agent's turn ends |
| `sk status --clear` | Remove that text |
| `sk notify <text>` | Send a notification that leads to this terminal |

A folder with the name of a command opens with `sk ./status`.

## Agents

```bash
sk install
```

This connects every agent below that it finds on your Mac. `sk install gemini` connects only that one, and `sk uninstall` takes everything out again, or only what you name.

| Agent | What it changes | Tested with |
| --- | --- | --- |
| Claude Code | Adds the plugin `skein` to your settings. In a Skein pane it works without this. | 2.1.358 |
| Gemini CLI | Links the extension `skein` | 0.46.0 |
| Codex | Adds hooks to `~/.codex/hooks.json`. Open `/hooks` in Codex once to allow them. | Not yet, written after the source of 0.180.0 |
| Copilot CLI | Adds `~/.copilot/hooks/skein.json` | Not yet, written after the documentation of 1.0.129 |

It also links a skill into `~/.agents/skills`, which tells agents when to use `sk status` and `sk notify`. Cursor and opencode read that folder too, but Skein does not show their state.

Everything is part of the app and is read from there, through the link `~/Library/Application Support/dev.local.terminal-prototype/app`. Skein sets that link at each start, so a new version brings its hooks and skill along, also when you move the app. Codex and Copilot need copies of the hooks, which Skein renews at its start. When the hooks of Codex change, allow them again. Outside Skein the hooks do nothing.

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

Click a workspace to open it. Click the open one to fold its terminals away, and again to show them. A folded workspace shows how many terminals it has and whether Claude needs you or has finished in one of them. Rest the pointer on a workspace and click the plus to start a terminal in its folder.

Double-click a workspace to rename it. Right-click it to choose its folder or close it. Its first terminal starts in that folder.

Rest the pointer on a terminal or workspace in the sidebar to see its CPU share, memory, programs, open ports and Git branch. A click on a port opens it in the browser. CPU is in percent of one core, as in Activity Monitor. The numbers are read only while the card is open. They include everything started from the terminal, except programs of other users, such as commands under `sudo`, and programs that detached themselves.

In a window narrower than 820 points the sidebar folds by itself. Halves of a split that get too narrow go on top of each other, and when they do not fit at all, only the focused one shows. [BRAND.md](BRAND.md) holds the name, mark, colors and layout rules.

## Notifications

While Skein is not in front, a notification tells you when Claude waits for you, fails or finishes, with the command it wants to run, its question or the first line of its answer. A click on it opens that terminal. Requests that are answered within a second stay silent, and only waiting and failed sessions play a sound. The number in the Dock counts the terminals where Claude waits or has news.

`sk notify` also comes while Skein is in front, as long as you look at another terminal. Other programs can notify too, with the escape sequences OSC 9 and OSC 777. A bell makes the Dock icon bounce once.

macOS asks for permission when the first Claude session starts. Sounds and banners can be changed in System Settings, Notifications, Skein.

## Closing

Closing a terminal or quitting asks first while Claude is busy, a program runs in the foreground, or a program in the background listens on a port. Other background jobs end without a question.

## Files

Cmd+click a path in a terminal to open the file in a new tab, at the line if the path ends in one, such as `src/main.swift:12`. In programs that handle the mouse themselves, such as Claude Code in full screen, it is Shift+Cmd+click. Files open in `$VISUAL`, `$EDITOR` or vim, in this order. Pictures, PDFs, audio and video open in their default app.

## After a restart

Tabs, splits, folders and agent sessions come back. A session shows as "Paused" and continues when you open its tab, for example with `claude --resume`, so many sessions do not start at once. Options from the first start, such as `--model`, are not passed again. Other programs and the scrollback are not restored.

If the file with the saved workspaces cannot be read, Skein says so, keeps it under a new name and starts with new workspaces.

## How the status works

`Bundle/agents` holds what Skein brings for each agent: hooks that call `sk hook`, which reports to the app on `127.0.0.1` with a token per app start. They run next to your own hooks. The app puts the events of every agent in the words of Claude Code, in `AgentEvents.swift`.

Each pane starts zsh with a `claude` function that adds `--plugin-dir` with the plugin, so Claude Code needs no install there. The plugin also holds the skill, as `/skein:skein`. Claude Code may ask once before the first use.

While Claude works, the sidebar shows its own `sk status` text, else its task list as "2/5 Fix the login", else "Working". A turn that ends while background agents still run shows as "Waiting for 2 agents", not as finished. A `claude` that Claude itself starts in the same terminal does not change the status.

The function covers `claude` typed in zsh, not calls by full path, from scripts or from other shells. `sk install` covers those too. In a sandboxed Claude session the hooks still work, but `sk` needs `sandbox.network.allowLocalBinding` in the Claude Code settings.

The other agents differ in some points:

- Gemini has no window title of its own for a session, so the first line of your first prompt names the tab. While it works, the sidebar shows the topic that it reports.
- Codex keeps a server in the background with the environment of the terminal that started it, which would mix up the tabs. Once its hooks are installed, a `codex` function in the panes adds `--no-daemon`. The sandbox of Codex blocks `sk status` and `sk notify`, but not the hooks.
- Copilot does not name the tool that waits for your approval, so the sidebar shows "Needs your input". It reports nothing when you interrupt it, so the tab shows "Working" until the next turn ends.

The app writes its zsh startup file and the saved workspaces to `~/Library/Application Support/dev.local.terminal-prototype/`.

Hooks are silent between your approval of a tool and the end of that tool. In that gap the spinner in the window title of Claude, Gemini and Codex switches the status back to working.

`sk` uses the same local server. The app leaves its port and token in `connection.json` in the folder above, readable only for you, and removes the file when it quits.

## Tests

```bash
scripts/test.sh
```

Four suites run only when asked: `LiveClaudeTests` starts short Haiku sessions with your account, `LiveGeminiTests` a Gemini session, `WindowPictureTests` saves pictures of every sidebar state, `SitePictureTests` draws the pictures of the website. The first lines of each file show the command.

`scripts/bundle.sh test` builds `build/SkeinTest.app`, which runs beside Skein with data of its own. Start it from there: macOS refuses notifications to an app in the temporary folder.

`Sources/TerminalPrototype/Engine` is the only code that uses the engine package, [libghostty-spm](https://github.com/Lakr233/libghostty-spm), which is pinned to an exact version.

## Website

`site` holds the landing page: plain HTML, CSS and JavaScript without a build step. To see it on your Mac:

```bash
python3 -m http.server 8741 --bind 127.0.0.1 --directory site
```

The window pictures come from the real app with made-up projects and sessions. Draw them again when the window changes:

```bash
SITE_PICTURES="$PWD/site/images" scripts/test.sh --filter SitePictureTests
```

The lines beside the window end at the sidebar rows. If the rows move, correct `ROWS` in `site/skein.js`. `site/images/social.png` is a picture of the page itself, 1200 by 630, for link previews.

The page is live at https://skein.synode.dev, as static assets on Cloudflare Workers. The account and the domain are in `wrangler.jsonc`. To deploy a change:

```bash
pnpm dlx wrangler@4 deploy
```

## License

Skein is under the [MIT License](LICENSE). Two parts have licenses of their own: the status icons are [Solar](https://www.figma.com/community/file/1166831539721848736) by 480 Design under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), and the fonts in `site/fonts` are under the SIL Open Font License, with the texts beside them.
