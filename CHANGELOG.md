# Changelog

## 0.3.0 (2026-12-28)

### New

- **sidebar:** Fold a workspace with every click. A double-click no longer renames it, a right-click does
- **sidebar:** Start a workspace from the bottom, for a folder or blank
- **sidebar:** Drag an empty place to move the window

### Fixed

- **git:** Align the commit form with the list
- **git:** Show the email example as plain text
- **output:** Leave a backslash out of a pick
- **settings:** Fit the Appearance page
- **app:** Write dates and numbers in English
- **sidebar:** Show a new tab in a folded workspace

### Faster

- **git:** Open New Repository at once

## 0.2.1 (2026-12-26)

### Better

- Pick from Output (⇧⌘E) opens faster in a terminal with a long output.
- Its hint says that ⌥↩ opens folders too, and an empty search no longer explains keys that have nothing to act on.

### Fixed

- `sk status` and `sk notify` gave up after one second, which could end the script that called them while the Mac was busy. They now wait up to 5 seconds.

## 0.2 (2026-12-26)

### New

- **Layouts.** Shell > Save Workspace as Layout keeps the tabs, the splits and a command for each terminal. Open Layout brings them back and starts the commands.
- **Pick from Output.** ⇧⌘E lists the files, web addresses, commits, IDs and IP addresses in the output of a terminal. Return puts one on the command line, ⇧↩ copies it, ⌥↩ opens a file or web address.
- **How a command ended.** The pinned command, the history and the menu of the terminal show the exit code of a failed command and how long it ran.

### Fixed

- After a paste, the completions belonged to the line from before.

## 0.1 (2026-12-26)

The first version of Skein that you do not have to build yourself. It runs on Apple silicon and Intel, on macOS 15 or later.
