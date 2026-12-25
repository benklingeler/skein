# Brand

**Name:** Skein, a flock flying in a V: many sessions, one direction. The storage keeps the first name (bundle ID `dev.local.terminal-prototype`, data folder, Swift module), so saved workspaces carry over.

**Mark:** two wings that form a shell prompt, the lower one coral. It is the app icon and never appears in the window, where it would read as one more status symbol. [Mark.swift](scripts/icon/Mark.swift) is its only source. [scripts/icon.sh](scripts/icon.sh) draws the app icon from it: a flat Night tile on the macOS icon grid, with the mark at 56% of the tile's height.

**Colors** ([Palette.swift](Sources/TerminalPrototype/Brand/Palette.swift))

| Name | Light | Dark | Use |
|---|---|---|---|
| Frame | `#ECEFF1` | `#1F2327` | the window around the terminals |
| Sheet | `#FFFFFF` | `#14171A` | terminals |
| Line | `#D9DEE2` | `#2E343A` | edges of a terminal, the outline around the halves of a split in the sidebar |
| Selection | `#FFFFFF` | `#2E343A` | the open row in the sidebar, the card that opens on hover |
| Text | `#1B1F22` | `#E6E9EB` | names and titles |
| Muted | `#5C666E` | `#9BA3AA` | everything secondary, the outline of the focused half |
| Coral | `#C4341D` | `#FF6A52` | only what needs you: a waiting or failed session |

The icon uses Night `#1B1F22`, white and `#FF6A52`. No gradients, no second accent, and a shadow only under the hover card, which lies above the window. Text has a contrast of at least 4.5 to 1.

**Icons:** the status icons are [Solar](https://www.figma.com/community/file/1166831539721848736) in the Bold style, by 480 Design under CC BY 4.0. [SolarIcon.swift](Sources/TerminalPrototype/Brand/SolarIcon.swift) holds them, and [Credits.html](Bundle/Credits.html) puts the credit into the About window. Each status has its own shape. Only a finished session keeps its check once you have seen it, and turns from Text to Muted. The spinner, the toolbar and the arrow at a port are the system's own (SF Symbols).

**Type:** SF Pro for the window, JetBrains Mono (built into Ghostty) for the terminals. Semibold for names of workspaces and the title, regular for the rest.

**Layout:** one flat frame with the terminals as sheets, 8 points apart. The buttons in the title bar end where the terminals end. The layout follows the window:

| Window | Sidebar | Splits |
|---|---|---|
| 820 points or wider | list, or rail if you fold it | as you made them |
| narrower | rail with symbol and number | halves below 220 points go on top of each other |
| too small for all halves | rail | only the focused half |

**Voice:** short and literal. Say what a session needs ("Allow Bash?", "Has a question"), without exclamation marks or cheer.
