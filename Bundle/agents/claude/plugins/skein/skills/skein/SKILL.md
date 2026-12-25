---
name: skein
description: Reports progress in the sidebar of the Skein terminal and sends Mac notifications from it. Use when TERMINAL_SK is set and a job has several stages or runs longer than a few minutes, when the user asks to be told or notified about something, or when they want a file or folder opened in a new tab.
allowed-tools: Bash(sk status *) Bash(sk notify *)
---

# Skein

The user runs several sessions side by side in Skein and sees one line per session in its sidebar. `sk` changes what they see. It works only where `TERMINAL_SK` is set; elsewhere leave it alone.

Skein already shows by itself when you work, wait for an approval or an answer, finish or fail. If you keep a task list, it may show the current task too. The first line of your last answer goes into the notification. Do not repeat any of that with `sk`.

## Progress

```bash
sk status "Migrating customers, 3 of 12"
```

- For stages that the task list does not show: a long migration, a deploy, a test run in parts.
- Under 40 characters, the changing part first or right after the noun. Say what happens, not that you work.
- Set it when a stage begins, not after every command. It disappears at the end of your turn; `sk status --clear` removes it earlier.

## Notification

```bash
sk notify "The staging deploy is live"
```

- When the user asked to be told, or when something happens in the middle of a long job that they would want to act on now.
- Not right before you end your turn, because Skein announces that itself.
- One short sentence with the result. No secrets, since it can show on a locked screen.

## Tabs

`sk <folder>` opens a terminal in that folder, `sk <file>:<line>` opens a file, `sk -w <folder>` opens a workspace. Each brings Skein to the front and moves the user there, so use them only when the user asks.

If `sk` fails, for example because a sandbox blocks it, go on with the work and do not ask for permission. The status is a convenience.
