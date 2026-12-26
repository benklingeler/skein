# Brand

<img src="docs/icon.png" width="96" alt="The Skein icon">

**Name:** Skein, a flock flying in a V: many sessions, one direction. The bundle ID and the data folder are `dev.synode.skein`. Only the Swift module keeps the first name, `TerminalPrototype`.

**Mark:** Slipstream, lines of terminal output lifted by a wing you do not see. The middle line is coral: the session that needs you. Lines swell and thin with the space between them and never touch. The mark is the app icon and never appears in the window, where it would read as one more status symbol.

[Mark.swift](scripts/icon/Mark.swift) is its source, and [scripts/icon.sh](scripts/icon.sh) draws the app icon from it. The website and the [banner](scripts/banner.mjs) of the README stretch the same lines to the width of a page. The lines run from edge to edge of a light tile. Small icons get fewer lines, not a scaled copy:

| Icon | Lines |
|---|---|
| 128 points and up | 11 |
| 64 points | 7 |
| 32 points | 5 |
| 16 points | 3 |

The versions for 16 and 32 points show on Retina displays. Other displays scale the one with 7 lines down, because macOS 27 puts a black frame around pictures that small. macOS also redraws the background of the icon, so check a changed icon in the Finder and the Dock, not only as a file.

**Colors** ([Palette.swift](Sources/TerminalPrototype/Brand/Palette.swift))

| Name | Light | Dark | Use |
|---|---|---|---|
| Frame | `#ECEFF1` | `#1F2327` | the window around the terminals |
| Sheet | `#FFFFFF` | `#14171A` | terminals |
| Line | `#D9DEE2` | `#2E343A` | edges of a terminal, the outline around the halves of a split in the sidebar |
| Selection | `#FFFFFF` | `#2E343A` | the open row in the sidebar, the card that opens on hover |
| Highlight | `#E3E8EC` | `#424A52` | the chosen row in what stands on Selection itself |
| Text | `#1B1F22` | `#E6E9EB` | names and titles |
| Muted | `#5C666E` | `#9BA3AA` | everything secondary, the outline of the focused half |
| Coral | `#C4341D` | `#FF6A52` | only what needs you: a waiting or failed session, a conflict, something that git could not do |
| Added | `#1F7A4D` | `#6CC495` | new lines in a diff, nothing else |
| Removed | `#C4341D` | `#FF7A66` | old lines in a diff, nothing else |

The icon uses Paper `#F4F4F1`, Ink `#111315` and a coral of its own, `#FF4B2E`. No gradients, no second accent, and a shadow only under what lies above the window: the hover card, the completion menu with its hint, the search panel and the git panel. All of them stand on Selection with an edge of Line. The colors inside a terminal come from the theme that the user chose. A theme never changes the frame around it. Text has a contrast of at least 4.5 to 1.

**Icons:** the status icons are [Solar](https://www.figma.com/community/file/1166831539721848736) in the Bold style, by 480 Design under CC BY 4.0. [SolarIcon.swift](Sources/TerminalPrototype/Brand/SolarIcon.swift) holds them, and [Credits.html](Bundle/Credits.html) puts the credit into the About window. Each status has its own shape. Only a finished session keeps its check once you have seen it, and turns from Text to Muted. The spinner, the toolbar, the find bar, the arrow at a port, the arrow and plus at a workspace and everything about git are the system's own (SF Symbols). The checks of a host have the shapes of a session: spinner, check, triangle, pause.

**Hosts:** the marks of GitHub, GitLab and Bitbucket ([HostMark.swift](Sources/TerminalPrototype/Brand/HostMark.swift)) come from [Simple Icons](https://simpleicons.org) and stand in one color, the one of the text beside them. They only say where a repository is, and belong to these companies.

**Project icons** ([WorkspaceIcon.swift](Sources/TerminalPrototype/UI/WorkspaceIcon.swift)): a workspace shows the icon of its project, the only place for colors that are not ours. It is a square with round corners, 20 points in the list and 28 in the rail. A drawing without a background gets a white or black one, whichever shows it. Without an icon, a symbol of the system that fits the name stands on a neutral square ([ProjectSymbol.swift](Sources/TerminalPrototype/Model/ProjectSymbol.swift)), or the first letters if none fits. No symbol there looks like a status. In the rail, a folded workspace carries its state or its number of terminals on the lower right corner, with a gap of 2 points around it.

**Type:** SF Pro for the window, JetBrains Mono (built into Ghostty) for the terminals. Semibold for names of workspaces and the title, regular for the rest.

**Layout:** one flat frame with the terminals as sheets, 8 points apart. The buttons in the title bar end where the terminals end. The layout follows the window:

| Window | Sidebar | Splits |
|---|---|---|
| 820 points or wider | list, or rail if you fold it | as you made them |
| narrower | rail with project icons, symbols and numbers | halves below 220 points go on top of each other |
| too small for all halves | rail | only the focused half |

The bar at the bottom takes the place of the gap there: 28 points high, on the frame, without a line above it. The repository stands at its right end and what git says left of it. In a narrow window it loses words first, then the branch, and never the next step. The git panel opens above it, 400 points wide. The list keeps its place, and a file or commit opens left of it.

**Opacity:** 100% unless the user lowers it, down to 60%. Then the desktop shows through the frame and the terminals, always blurred. The frame lets more of it through than the terminals. Text, selections and everything that lies above the window stay solid.

**Over a terminal:** a line of 3 points at the upper edge for progress, in Text at 70%, in Muted while it is paused and in Coral once it failed. A scrollbar that shows while the terminal scrolls or the pointer is on it. The address of a link under the pointer at the lower left. In the sidebar, a line of 2 points shows where a dragged tab or workspace goes.

**Motion:** only when something changed, and short. What changes in its place fades in 0.12 seconds: colors, cards, the terminal of another tab. What changes its place moves there in 0.2 seconds: halves, rows, the title. What follows the pointer or changes while you type or a program runs does so at once: the size of the window, a dragged divider, titles and numbers. The hand waves once when a session starts to wait. Besides the system's spinner and the line of a program that does not know how far it is, nothing in the window moves all the time. The website shows more, but there too every movement means something: the coral line goes to the session that needs you. Reduced motion shows the last state at once.

**Voice:** short and literal. Say what a session needs ("Allow Bash?", "Has a question"), without exclamation marks or cheer.
