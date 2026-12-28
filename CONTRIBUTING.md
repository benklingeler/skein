# Contributing

Bug reports, ideas and pull requests are welcome. For a larger change, open an [issue](https://github.com/benklingeler/skein/issues) first, so that nobody works for nothing.

## Start

You need Xcode 26 or later. The checks also use ShellCheck and Gitleaks: `brew install shellcheck gitleaks`. CI builds with the Xcode in `.xcode-version`.

```bash
scripts/setup.sh
scripts/dev.sh
```

The setup downloads the engine and turns on two Git hooks. One checks the commit message, the other uses Gitleaks to look for keys and tokens in what you commit.

`scripts/dev.sh` builds and opens `build/SkeinTest.app`, which runs beside Skein with data of its own, to try a change. Start it from there: macOS refuses notifications to an app in the temporary folder. `scripts/bundle.sh` builds `build/Skein.app`.

The Swift module still has the first name of the app, `TerminalPrototype`. `Sources/TerminalPrototype/Engine` is the only code that uses the engine package, [libghostty-spm](https://github.com/Lakr233/libghostty-spm), which is pinned to an exact version. `Sources/sk` is the command, and `Bundle/agents` holds the hooks. [How the status works](docs/agents.md#how-the-status-works) explains the way from an agent to the sidebar. [AGENTS.md](AGENTS.md) lists the rules and traps, for people as much as for coding agents.

## Before a commit

```bash
scripts/check.sh
```

This runs the linters, checks the paths in the documents, and runs all tests. `scripts/test.sh` runs the tests alone, and `scripts/test.sh --filter SplitTreeTests` one suite. Six suites run only when asked: `LiveClaudeTests` starts short Haiku sessions with your account, `LiveGeminiTests` a Gemini session, `WindowPictureTests` saves pictures of every sidebar state, `GitPictureTests` of everything about git, `MotionPictureTests` of the way between two states, and `SitePictureTests` draws the pictures of the website. The first lines of each file show the command.

If a change is visible in the window, draw the pictures with `WindowPictureTests` or `GitPictureTests` in light and dark, and keep to [BRAND.md](BRAND.md).

The tests for git work with real repositories in temporary folders, see `GitSandbox`. Folders and a stub stand in for GitHub and GitLab, so no test reads your accounts, your settings of git or your keychain. Keep it that way in new ones.

## Commits

`<type>(<scope>): <subject>`, for example `fix(sidebar): keep the open row in view`. The types are feat, fix, docs, style, refactor, perf, test, build, ci, chore and revert. A `!` before the colon marks a breaking change. The changelog and the next version come from these messages.

## Website and pictures

`site` holds the landing page: plain HTML, CSS and JavaScript without a build step. To see it on your Mac:

```bash
python3 -m http.server 8741 --bind 127.0.0.1 --directory site
```

The window pictures, also those in the README, come from the real app with made-up projects and sessions. Draw them again when the window changes. This needs a Retina display, which does not have to be the main one:

```bash
SITE_PICTURES="$PWD/site/images" scripts/test.sh --filter SitePictureTests
```

- `window-*` is the first picture, and `scene-2-*` and `scene-3-*` are the later states of its sidebar.
- `width-*` is the same window every 50 points, for the one that visitors drag.
- The lines beside the window end at the sidebar rows. If the rows move, correct `ROWS` and `SCENES` in `site/skein.js`.
- `git-*` is the panel for Git with the changes of the first project, and `git-narrow-*` its list alone, for phones.
- `social.png` is a picture of the page itself, 1200 by 630, for link previews.

Everything that moves must stop with "Pause motion" and under reduced motion, in its last state.

`scripts/icon.sh` draws the app icon and `deno run -A scripts/banner.mjs` the lines at the top of the README. Both use the geometry of [Mark.swift](scripts/icon/Mark.swift).

[RUNBOOK.md](RUNBOOK.md) says how the maintainer releases the app and deploys the website.

## Security problems

Do not describe the problem in a public issue, because everyone can read it. Open an issue that only says you found one, and the maintainer will arrange a private way to send the details.

## Conduct

The [Code of Conduct](CODE_OF_CONDUCT.md) applies everywhere in this project.
