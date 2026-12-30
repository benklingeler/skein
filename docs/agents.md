# Agents

## What the installation changes

Install sk and Agent Hooks in the Skein menu runs `sk install` in a new tab. It links the `sk` command into `~/.local/bin` and connects every agent that it finds on your Mac:

| Agent | What it changes |
| --- | --- |
| Claude Code | Adds the plugin `skein` to your settings. In a Skein pane it works without this. |
| Gemini CLI | Links the extension `skein` |
| Codex | Adds hooks to `~/.codex/hooks.json`. Open `/hooks` in Codex once to allow them. |
| Copilot CLI | Adds `~/.copilot/hooks/skein.json` |

It also links a skill into `~/.agents/skills`, which tells agents when to use `sk status` and `sk notify`. Cursor and opencode read that folder too, but Skein does not show their state.

`sk uninstall` takes everything out again, or only the agents that you name. Name Codex or Copilot if its command is no longer on your Mac.

Everything is part of the app and is read from there, through the link `~/Library/Application Support/dev.synode.skein/app`. Skein sets that link at each start, so a new version brings its hooks and skill along, also when you move the app. Codex and Copilot need copies of the hooks, which Skein renews at its start. When the hooks of Codex change, allow them again. Outside Skein the hooks do nothing.

## How the status works

`Bundle/agents` holds what Skein brings for each agent: hooks that call `sk hook`, which reports to the app on `127.0.0.1` with a token per app start. They run next to your own hooks. The app puts the events of every agent in the words of Claude Code, in `AgentEvents.swift`.

Each pane starts zsh, bash or fish with a `claude` function that adds `--plugin-dir` with the plugin, so Claude Code needs no install there. The plugin also holds the skill, as `/skein:skein`. Claude Code may ask once before the first use.

While Claude works, the sidebar shows its own `sk status` text, else its task list as "2/5 Fix the login", else "Working". A turn that ends while background agents still run shows as "Waiting for 2 agents", not as finished. A `claude` that Claude itself starts in the same terminal does not change the status.

The function covers `claude` typed in that shell, not calls by full path, from scripts or from other shells. `sk install` covers those too. In a sandboxed Claude session the hooks still work, but `sk` needs `sandbox.network.allowLocalBinding` in the Claude Code settings.

Hooks are silent between your approval of a tool and the end of that tool. In that gap the spinner in the window title of Claude, Gemini and Codex switches the status back to working.

## Where the others differ

- Gemini has no window title of its own for a session, so the first line of your first prompt names the tab. While it works, the sidebar shows the topic that it reports.
- Codex keeps a server in the background with the environment of the terminal that started it, which would mix up the tabs. Once its hooks are installed, a `codex` function in the panes adds `--no-daemon`. The sandbox of Codex blocks `sk status` and `sk notify`, but not the hooks.
- Copilot does not name the tool that waits for your approval, so the sidebar shows "Needs your input". It reports nothing when you interrupt it, so the tab shows "Working" until the next turn ends.

## Files

The app writes its zsh startup file and the saved workspaces to `~/Library/Application Support/dev.synode.skein/`.

The same folder holds the history of commands (`commands.jsonl`), the snippets, the layouts, the accounts without their tokens, further windows in `windows`, and in `output` the last output of each terminal from a quit until it shows again. Tokens that you entered are in the keychain, and the settings in the defaults of `dev.synode.skein`.

When you ask for a command with `#`, the app starts the agent itself and keeps its hooks from reporting, so such a question never shows as a session in the sidebar. [Questions](using-skein.md#questions) says what the agent gets.

`sk` uses the same local server as the hooks. The app leaves its port and token in `connection.json` in that folder, readable only for you, and removes the file when it quits.
