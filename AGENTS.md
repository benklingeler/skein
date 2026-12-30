# Skein

A Mac terminal that shows which coding agent needs you: a Swift app with Ghostty's engine, installed with Homebrew. The website in `site` is static and lives at <https://skein.synode.dev>.

## Commands

| Command | Does |
| --- | --- |
| `scripts/setup.sh` | Turns on the Git hooks and downloads the engine |
| `scripts/dev.sh` | Builds SkeinTest, an app with data of its own, and opens it beside Skein. Quit a SkeinTest that still runs first |
| `scripts/test.sh` | Runs the tests. One suite alone: `scripts/test.sh --filter SplitTreeTests` |
| `scripts/check.sh` | Linters, paths in the documents and all tests. Has to pass before a commit |
| `scripts/bundle.sh` | Builds `build/Skein.app` |
| `scripts/prepare-release.sh` | Prepares a release on a branch, see [RUNBOOK.md](RUNBOOK.md) |

## Structure

- `Sources/Skein`: the app. `Engine` is the only folder that may import the Ghostty package.
- A new setting goes into `AppSettings.swift` and onto a page in `Sources/Skein/Settings`. `SettingsWindow.swift` holds the height of each page.
- `Sources/sk`: the command. `Sources/SkeinLink`: what the app and the command say to each other, without any UI.
- `Tests/SkeinTests`: the same folders as the app. `Support` holds what stands in for repositories, hosts and terminals, `Pictures` the suites that draw.
- `Bundle/agents`: hooks and the skill for each agent. `Bundle/shell`: what the terminals add to zsh, bash and fish. Both are copied into the app as they are.
- `site`: plain HTML, CSS and JavaScript without a build step. The window pictures in `site/images` are drawn by a test.
- [docs/agents.md](docs/agents.md) explains the way from an agent to the sidebar.

## Rules

- Everything visible follows [BRAND.md](BRAND.md). Coral only ever means that the user is needed.
- Hooks stay silent and never fail outside Skein or when the app is gone, because they run inside the sessions of other programs.
- Tests never read the accounts, Git settings, keychain or shell history of whoever runs them. `GitSandbox` makes real repositories in a temporary folder, `FakeHost` answers for GitHub and GitLab, and `PaneHarness` runs a shell that keeps its history in a folder of its own.
- The Swift code is laid out by hand, up to 120 characters a line. Do not run `swift format` over it; `scripts/lint.sh` checks only its rules, not its layout.
- Commits follow Conventional Commits, because changelog and version come from them. The scope `site` stays out of the changelog of the app.
- Never edit by hand: released parts of `CHANGELOG.md`, the two versions in `Bundle/Info.plist`, `Package.resolved`, `Bundle/AppIcon.icns`, the banners in `docs` and the pictures in `site/images`.

## Traps

- Call the scripts, not `swift build` or `swift test`. The Command Line Tools lack a macro that SwiftUI needs, so `scripts/env.sh` picks Xcode. Without `--disable-keychain` the download of the engine can hang on a hidden question.
- `LiveClaudeTests` and `LiveGeminiTests` start real sessions with the signed-in account. They run only when asked, by a variable that the first lines of the file name. The picture tests work the same way.
- All tests share the main thread. One that blocks it holds up all others, so wait with `wait(for:)` from `Patience.swift`.
- The tests need zsh as the login shell, or everything that waits for a prompt runs into its time limit. Those for fish and a newer bash run only where Homebrew has installed these shells.
- macOS refuses notifications to an app in the temporary folder. Start test builds from `build`.
- `plutil -replace` sorts `Info.plist`. Use it only on a copy, as `scripts/bundle.sh` does.
- When the hooks of Codex change, every user has to allow them again.

## Done means

`scripts/check.sh` passes. A visible change was drawn with `WindowPictureTests` or `GitPictureTests` and looked at in light and dark. A changed command, key, setting or path is changed in the documents too.
