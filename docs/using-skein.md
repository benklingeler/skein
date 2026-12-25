# Using Skein

## Workspaces and terminals

Click a workspace to open it. Click the open one to fold its terminals away, and again to show them. A folded workspace shows how many terminals it has and whether an agent needs you or has finished in one of them. Rest the pointer on a workspace and click the plus to start a terminal in its folder.

Right-click a workspace to choose its folder or close it. Its first terminal starts in that folder.

A new workspace takes its name from the project in its folder: the title of the README, else the name of the folder in a readable form, so `ticket-shop` becomes "Ticket Shop". Folders such as `website` get the project in front. If another workspace has that name, the new one is called after its folder or gets a number.

Double-click a workspace to rename it. Your name stays when you choose another folder. In the list, the field then opens with a name for the new folder: Return takes it, Escape keeps yours. An empty name goes back to the one that fits the folder. A name that you did not choose changes with the folder.

A workspace shows the icon of the project in its folder: a favicon, app icon or logo, such as `public/favicon.svg` or `AppIcon.icns`. To choose another one, put it at `.idea/icon.svg` or `.idea/icon.png`, where JetBrains editors look too. Skein looks when it starts and when the folder of the workspace changes. Without an icon you see a symbol that fits the name, such as a cart for "Ticket Shop", or else the first letters.

Right-click a terminal in the sidebar to show its folder in the Finder, copy the path of the folder or close the terminal.

In a window narrower than 820 points the sidebar folds by itself into a rail with the project icons, and with the state and number of each terminal. Halves of a split that get too narrow go on top of each other, and when they do not fit at all, only the focused one shows. Even Out Splits in the Shell menu gives every terminal in a row or column the same share. A double-click on the gap between two halves makes just these two equal.

## Find

Cmd+F searches the terminal and its scrollback. Return goes to the next match, from the newest to the oldest, and Shift+Return to the previous one. Escape closes the bar. Cmd+G opens it again with the last text.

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

Skein asks for the level at its first start. If you used it before there was this question, you have Engineer. Below the levels you can turn each of these on or off alone, and the ports without a web page too. Choosing a level again takes these changes back.

The words compare a terminal with your whole Mac. CPU is medium from 15% of all cores and high from 50%, memory from 10% and 25% of what is installed. In the list of a workspace, only terminals with a high value say so.

## Notifications

While Skein is not in front, a notification tells you when an agent waits for you, fails or finishes, with the command it wants to run, its question or the first line of its answer. A click on it opens that terminal. Requests that are answered within a second stay silent, and only waiting and failed sessions play a sound. The number in the Dock counts the terminals where an agent waits or has news.

`sk notify` also comes while Skein is in front, as long as you look at another terminal. Other programs can notify too, with the escape sequences OSC 9 and OSC 777. A bell makes the Dock icon bounce once.

macOS asks for permission when the first agent session starts. Sounds and banners can be changed in System Settings, Notifications, Skein.

## Files

Cmd+click a path in a terminal to open the file in a new tab, at the line if the path ends in one, such as `src/main.swift:12`. In programs that handle the mouse themselves, such as Claude Code in full screen, it is Shift+Cmd+click. Files open in `$VISUAL`, `$EDITOR` or vim, in this order. Pictures, PDFs, audio and video open in their default app.

## Closing

Closing a terminal or quitting asks first while an agent is busy, a program runs in the foreground, or a program in the background listens on a port. Other background jobs end without a question.

## After a restart

Tabs, splits, folders and agent sessions come back. A session shows as "Paused" and continues when you open its tab, for example with `claude --resume`, so many sessions do not start at once. Options from the first start, such as `--model`, are not passed again. Other programs and the scrollback are not restored.

If the file with the saved workspaces cannot be read, Skein says so, keeps it under a new name and starts with new workspaces.
