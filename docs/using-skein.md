# Using Skein

## Workspaces and terminals

Skein starts with one workspace for your home folder. New Workspace at the bottom of the sidebar makes another one: Choose Folder asks for its folder, Start Blank takes your home folder. Cmd+N makes one at once for the folder you are in.

Click a workspace to open it. Click the open one to fold its terminals away, and again to show them. The arrow that takes the place of the icon under the pointer folds any workspace without opening it. A folded workspace shows how many terminals it has and whether an agent needs you or has finished in one of them. Rest the pointer on a workspace and click the plus to start a terminal in its folder.

Right-click a workspace to rename it, choose its folder or close it. Its first terminal starts in that folder. Rename Workspace and Close Workspace are in the Shell menu too, for the open one. Cmd+W closes a terminal, and in a workspace without any it closes the workspace. The last workspace of a window stays.

A new workspace takes its name from the project in its folder: the title of the README, else the name of the folder in a readable form, so `ticket-shop` becomes "Ticket Shop". Folders such as `website` get the project in front. If another workspace has that name, the new one is called after its folder or gets a number.

A name that you gave a workspace stays when you choose another folder. In the list, the field then opens with a name for the new folder: Return takes it, Escape keeps yours. An empty name goes back to the one that fits the folder. A name that you did not choose changes with the folder.

A workspace shows the icon of the project in its folder: a favicon, app icon or logo, such as `public/favicon.svg` or `AppIcon.icns`. To choose another one, put it at `.idea/icon.svg` or `.idea/icon.png`, where JetBrains editors look too. Skein looks when it starts and when the folder of the workspace changes. Without an icon you see a symbol that fits the name, such as a cart for "Ticket Shop", or else the first letters.

A terminal is called after its program or folder. In the sidebar, a folder inside the one of the workspace stands without the path to it. Double-click it in the sidebar to give it a name of your own, which stays until you empty the field. Drag tabs and workspaces to put them in another order, also from one workspace into another. Drag an empty place in the sidebar to move the window. Shift+Cmd+T opens what you closed last, up to 20 terminals and workspaces back until you quit, with its folder, name and output. An agent session continues, other programs are not started again.

Right-click a terminal in the sidebar to rename it, show its folder in the Finder, copy the path of the folder or close the terminal.

In a window narrower than 820 points the sidebar folds by itself into a rail with the project icons, and with the state and number of each terminal. Halves of a split that get too narrow go on top of each other, and when they do not fit at all, only the focused one shows. Even Out Splits in the Shell menu gives every terminal in a row or column the same share. A double-click on the gap between two halves makes just these two equal, and Ctrl+Cmd with an arrow moves it. Shift+Cmd+Return shows the focused half alone until you press it again. Opt+Cmd+I sends what you type to all halves, for example to work on several servers. While that is on, all of them have the outline of the focused one, and a keyboard stands in the title bar.

## Windows

Shift+Cmd+N opens another window with a workspace for the folder you are in. Each window has its own workspaces. To give one a window of its own, choose Move Workspace to New Window in the Shell menu or right-click it. With several windows, both also move it to one of the others, which are listed by the workspace that is open there. What runs in it goes on. A window closes when its last workspace moves away.

Keep in Front in the Window menu leaves the window over those of all other apps, until you choose it again or quit.

The search for commands, terminals and output covers all windows, and Shift+Cmd+U also goes to a waiting agent in another one. The history, snippets and settings are the same everywhere.

Shift+Cmd+W closes a window with its workspaces, and Shift+Cmd+T in another window opens them again. Closing the last window quits Skein. When you quit, all windows come back at the next start.

## Completions

Tab opens a menu under the line with everything your shell can complete there: subcommands and options with their meaning, files, branches, hosts. It also opens by itself while you type. Tab and the arrows go through it, Return takes the selected entry, and Escape closes it. If nothing starts like the word, letters in the right order are enough, so `cko` finds `checkout`.

Skein asks your own shell for all of this, with your completions, functions and folder. Skein sends none of it anywhere. As in any other terminal, a completion can ask the program, and the program can ask its server, for example `kubectl get pods` for the names of your pods.

Where your shell has no completions for a program, Skein asks the ones that can answer: `kubectl`, `docker compose`, `helm`, `terraform`, `npm`, `aws` and others. For `claude`, `codex`, `gemini`, `node`, `swift`, `uv` and a few more it reads their help. For all other programs the menu shows words that you used with them before, and behind a `-` the options from their page in the manual. Once you have run the help yourself, such as `tool --help`, it also lists the subcommands and options from there.

Behind `npm run`, `pnpm`, `yarn` and `bun`, each script in your `package.json` shows what it runs.

In gray stands the rest of the last command in the history of your shell that began like the line. The right arrow takes it. If you use the plugin zsh-autosuggestions, that one stays in charge, and in fish its own suggestions do.

A click into the line moves the cursor there, in zsh, bash and fish.

## Shells

New terminals start the login shell of your account. The Terminal page of the settings has a choice of the others that are installed: zsh, bash and fish.

| | zsh | fish | bash 5 | bash of macOS (3.2) |
|---|---|---|---|---|
| Menu of completions and questions with `#` | yes | yes | yes | no |
| History, snippets, output after a restart, tabs that start with a command | yes | yes | yes | yes |

bash itself knows few completions and often no meanings for them. Skein loads the files that Homebrew installs with programs such as git and pnpm. The package `bash-completion` of Homebrew adds many more. Skein is tested with fish 4.10 and bash 5.3. The rest of the terminal does not depend on the shell.

## Questions

Type `#` and what you want to do, then press Tab:

```
# show the five largest files in this folder
```

An agent on your Mac writes the command into the line, and a hint under it says what it does. It never runs by itself: Return does that. Cmd+I starts such a line. Shift+Cmd+I asks for a fix after a command that failed.

If only the name of a program was mistyped, as in `gti status`, Shift+Cmd+I puts the right one into the line at once. Skein finds it among your programs and the commands you have used, without an agent.

Skein uses the first of `claude`, `codex`, `gemini` and `ollama` that it finds, or the one that you choose on the Commands page of the settings, where you can also turn this off. The program runs with your own account. Claude gets no tools and Ollama has none, so they can only answer. Codex runs in its read-only sandbox and Gemini in its plan mode, where they can read files but not change them. Each gets your question, the path of the folder, and which project files are in it, such as `package.json`. For a fix it also gets the command and the end of its output, up to 60 lines. All but Ollama send this to their provider.

`claude` is tested. The calls for Codex, Gemini and Ollama follow their documentation and are not yet tested with a real answer. If Gemini has no account yet, the hint tells you to run `gemini` once and sign in.

## Search

| Key | Finds |
|---|---|
| Shift+Cmd+P | commands of the menus, terminals and workspaces |
| Shift+Cmd+H | commands you ran, with their folder, how long they took and whether they failed |
| Shift+Cmd+S | your snippets |
| Shift+Cmd+F | text in the output of all terminals |
| Shift+Cmd+E | files, folders, web addresses, commits, IDs and IP addresses in the output of this terminal |
| Shift+Cmd+O | repositories on this Mac |

Return puts a command into the terminal without running it. Cmd+Backspace takes one out of the history.

Skein keeps its own list of the last 10,000 commands in a file that only you can read. What your zsh leaves out with `HISTORY_IGNORE` or `HIST_IGNORE_SPACE` is left out here too, and so is what bash leaves out with `HISTIGNORE` or `ignorespace`. The Commands page of the settings clears the list. If you turn off "Keep commands after quitting" there, new commands stay out of the file, but what it already holds remains until you clear the list.

A snippet is a command with a name. Write `{{host}}` for a part that changes, and Skein asks for it each time. Save as Snippet in the Command menu starts one from the line you are typing, or from the last command.

Shift+Cmd+E picks something from the last 2,000 lines of the output, the newest first. Return puts it into the terminal, for a shell in quotes where it needs them. Shift+Return copies it, and Option+Return opens a file, folder or web address in a new tab or the browser. A name counts as a file only if it exists, seen from the folder of the terminal.

Cmd+F searches one terminal and its scrollback. Return goes to the next match, from the newest to the oldest, and Shift+Return to the previous one. Escape closes the bar. Cmd+G opens it again with the last text. Cmd+E takes the selected text for the search.

## Commands and their output

While you scroll up through a long output, its command stays in view at the upper edge, with its exit code if it failed and its time if it took a second or longer. A click on it goes there. A right-click in the terminal tells the same about the last command. The Terminal page of the settings can turn this off.

Cmd+Up and Cmd+Down go from one command to the next in the output. Shift+Cmd+C copies what the last command printed, and Cmd+S saves the output of the terminal to a file. A right-click in a terminal has both too, and Copy Output of This Command for the one under the pointer. Three clicks with Cmd select that output.

Files that you drop on a terminal come as paths, for example to finish a command. The services of other apps, under Services in the Skein menu, work with the selected text.

Cmd+K clears the output. If a program leaves strange characters or no cursor behind, Opt+Cmd+R resets the terminal.

A program that reports its progress, such as a download, shows it as a line at the upper edge of the terminal and in the sidebar. A command that took longer than 15 seconds sends a notification when it ends, if you are not looking at its terminal.

## Layouts

A layout is a workspace to open again and again: its folder, its tabs and splits, and a command for each terminal. Save Workspace as Layout in the Shell menu starts one from the workspace you are in, with the commands that run in it at that moment. Open Layout opens a new workspace like it and starts the commands, also in tabs that you do not see yet. The layouts are in the search of Shift+Cmd+P too.

The Layouts page of the settings changes the name and the commands, or deletes a layout. An agent starts with a new session each time. If a folder is gone, the terminal opens in the folder of the layout.

## What is running

Rest the pointer on a terminal or workspace in the sidebar to see its CPU share, memory, programs, open ports and Git branch. A click on a port opens it in the browser. Ports that show no page there are left out: the channels of the agents themselves, databases, the debugger of Node, and all numbers from 49152 up, which macOS hands out to programs that did not ask for one. If your own server uses such a number, turn on "Ports without a web page" in the settings. CPU is in percent of one core, as in Activity Monitor. The numbers are read only while the card is open. They include everything started from the terminal, except programs of other users, such as commands under `sudo`, and programs that detached themselves.

## How much Skein shows

The Detail page of the settings has three levels:

| | Simple | Builder | Engineer |
|---|---|---|---|
| CPU and memory | Low, Medium, High | Low, Medium, High | numbers |
| Programs in each terminal | no | no | yes |
| An agent asks for a tool | "Wants to run a command" | "Allow Bash?" | "Allow Bash?" |
| Folders | name | path | path |
| Git branch | no | yes | yes |

Skein asks for the level at its first start. Below the levels you can turn each of these on or off alone, and the ports without a web page too. Choosing a level again takes these changes back.

The words compare a terminal with your whole Mac. CPU is medium from 15% of all cores and high from 50%, memory from 10% and 25% of what is installed. In the list of a workspace, only terminals with a high value say so.

## Git

The bar at the bottom of the window shows the repository of the terminal you are in, at its right end: the project on GitHub or GitLab, the branch, the changes since the last commit, the pull or merge request with its checks, and a button for what comes next:

| Button | What it does |
|---|---|
| Publish Repository… | Puts a repository that is only on this Mac on GitHub or GitLab |
| Publish Branch | Pushes a new branch |
| Pull 3 | Gets three new commits |
| Push 2 | Sends two of yours |
| Sync ↓3 ↑2 | Gets theirs, then pushes yours |
| Finish Branch… | Goes back to the default branch and deletes a branch that is gone on the host, mostly because it was merged |
| Up to date | Looks for new commits |
| Not checked | The last look failed, mostly without a connection. A click tries again |

Skein looks for new commits by itself every 15 minutes in the repositories that are on the screen, and again after a minute if there was no connection. The Git page of the settings changes that, turns it off, and says what happens if both sides have new commits. Cmd+/ hides the bar. Everything in it is in the Git menu too.

**Changes.** A click on the changes opens the list of files, and a click on a file shows what is different in it. All files go into the next commit until you take the check mark away from some. Cmd+Return commits, Shift+Cmd+Return pushes too, and for 12 seconds the bar has an Undo. What an agent writes before you saw it in the list stays out of the commit. What you discard goes to the Trash. New files that can hold passwords or keys, such as `.env`, get a warning with a button that adds them to `.gitignore`. Set Aside puts changes away until you bring them back; git calls that a stash.

**Branches.** A click switches, also to a branch that is only on the host. Type a new name to create one. Rename, Merge and Delete are in the menu of each branch, and a deleted one comes back with Undo. If changes are in the way, Skein asks whether to take them along or set them aside. A branch goes to a branch of the same name on the host, also if it began at `origin/main` and git would follow that one. With `push.default` set to `upstream`, Skein pushes to the branch that git follows.

**Requests.** On a branch that the host knows, the bar offers a new pull or merge request. Title and description come from your commits, or from the template of the project. Without an account in Skein it opens the page in your browser instead.

**If something fails,** the bar says what, and has a button for what helps. For a protected branch, that is one that takes your commits to a new branch. After a conflict, the list has the files with Keep Mine and Take Theirs, or opens them at the first conflict. Take Back returns to how it was before. Changes that you had not committed stay out of a pull and come back at the end; only if the pull touches the same files, Skein asks first.

## Repositories

New Repository in the Git menu creates one here and on the host in one step. Skein looks at the repositories beside it to find the right place: if the ones in `~/Code/clients/acme` are in the group `agency/clients/acme`, the new one goes there too, with the same SSH key and the same email address for commits. One level up it works as well. For the first repository of a new client, Skein suggests the new group and creates it. You can choose any other group or account, or keep the repository on this Mac.

It can start from a folder with files too. Folders that a program fills, such as `node_modules`, files that can hold passwords or keys, and files that are too large for the hosts are left out of the first commit, unless you want them in. Publish Repository does the same for one that was never pushed.

Clone Repository searches the projects of all your accounts, or takes an address. It suggests the folder in the same way, from the group.

Ctrl+Cmd+R lists every repository on this Mac with its branch, its changes and its next step. Filters show the ones with changes, with something to pull or push, or that are only here. Pull All gets new commits for all that have no changes and no commits of their own. Shift+Cmd+O searches them by name. A click goes to the workspace of the repository, or makes one.

Skein looks for repositories in usual folders such as `~/Code`, `~/Projects` and `~/Developer`, until you choose others on the Git page of the settings.

## Accounts

The Git page of the settings connects accounts on GitHub, GitLab and your own servers with either of them, also several on the same host. Find on This Mac offers those that `gh`, `glab` and your SSH keys already know. For the keys, it asks GitHub and GitLab over SSH whose they are. While no account is connected, this happens once by itself when you open the page. An account can have its own name and email address for commits, which go into its new repositories.

| | with a token | with an SSH key only |
|---|---|---|
| Clone by address, pull, push | yes | yes |
| New project in a group of GitLab that exists | yes | yes |
| New repository on GitHub, new groups | yes | no |
| List of groups and projects, requests, checks | yes | no |

A token that you enter is kept in the keychain. For an account from `gh` or `glab`, Skein asks that program for the token when it needs one.

Skein runs the git of your Mac, with your settings, SSH keys and hooks. Apart from the search for accounts, it only connects to the hosts of your repositories and accounts.

## Notifications

While Skein is not in front, a notification tells you when an agent waits for you, fails or finishes, with the command it wants to run, its question or the first line of its answer. A click on it opens that terminal. Requests that are answered within a second stay silent, and only waiting and failed sessions play a sound. The number in the Dock counts the terminals where an agent waits or has news. A right-click on the icon lists them.

`sk notify` also comes while Skein is in front, as long as you look at another terminal. Other programs can notify too, with the escape sequences OSC 9 and OSC 777. A bell makes the Dock icon bounce once.

A program that asks for a password while you look at something else also counts as waiting for you, for example a long installation that needs `sudo` at its end. The sidebar marks its terminal, a notification comes, and Shift+Cmd+U goes there. Skein sees it when the program hides what is typed and its last line ends like a question, which works for `sudo` and `ssh`.

macOS asks for permission when the first agent session starts. Sounds and banners can be changed in System Settings, Notifications, Skein.

## Files

Cmd+click a path in a terminal to open the file in a new tab, at the line if the path ends in one, such as `src/main.swift:12`. In programs that handle the mouse themselves, such as Claude Code in full screen, it is Shift+Cmd+click. Files open in `$VISUAL`, `$EDITOR` or vim, in this order. Pictures, PDFs, audio and video open in their default app.

Right-click a web address or the path of a file to open or copy it.

## From other apps

The Terminal page of the settings has two entries for this:

- **Show or hide Skein:** keys that work in every app. They bring Skein to the front, and hide it when it is there already.
- **Open ssh links and .command files:** Use Skein makes it the app for both. An ssh link opens a new tab with `ssh`, a `.command` file runs in one.

Drop a folder on the Skein icon in the Dock to open a tab there. In the Finder, right-click a folder and choose New Skein Tab Here or New Skein Workspace Here under Services. If they are missing, turn them on in System Settings, Keyboard, Keyboard Shortcuts, Services.

While a program such as `sudo` or `ssh` asks for a password, Skein keeps other apps from reading what you type. Secure Keyboard Entry in the Skein menu does so all the time that Skein is in front. A program on another computer that asks for a password through `ssh` is not noticed, so turn it on for that.

## Look and keys

The Appearance page of the settings has themes for light and dark, the opacity, the font, its size, the height of the lines and the cursor. With an opacity below 100%, the blurred desktop shows through the window. Text stays solid, and so does the whole window in full screen. On the Shortcuts page, click the keys of a command and type others. Delete takes them away.

## VoiceOver

VoiceOver reads the last 5,000 rows of a terminal line by line, with the place of the cursor and the selected text. It also says the selected entry of the menu of completions and the answer to a question. Each terminal is called by its title, so that splits can be told apart. This is covered by automated tests, but not yet tried with VoiceOver itself.

## Closing

Closing a terminal, a workspace or a window, or quitting, asks first while an agent is busy, a program runs in the foreground, or a program in the background listens on a port. Other background jobs end without a question.

## After a restart

Windows, tabs, splits, folders and agent sessions come back. A session shows as "Paused" and continues when you open its tab, for example with `claude --resume`, so many sessions do not start at once. Options from the first start, such as `--model`, are not passed again. Other programs are not started again.

The last 2,000 lines of output come back above the new prompt, in terminals with zsh, bash or fish. An agent session shows its conversation again itself. Skein saves them when it quits, in files that only you can read, and deletes each one once it shows again. The Terminal page of the settings turns this off.

If the file with the saved workspaces cannot be read, Skein says so, keeps it under a new name and starts with a new workspace.
