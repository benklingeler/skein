# Contributing

Bug reports, ideas and pull requests are welcome. For a larger change, open an issue first, so that nobody works for nothing.

## Build

```bash
scripts/bundle.sh
```

This builds `build/Skein.app`. `scripts/bundle.sh test` builds `build/SkeinTest.app`, which runs beside Skein with data of its own, to try a change. Start it from there: macOS refuses notifications to an app in the temporary folder.

The Swift module still has the first name of the app, `TerminalPrototype`. `Sources/TerminalPrototype/Engine` is the only code that uses the engine package, [libghostty-spm](https://github.com/Lakr233/libghostty-spm), which is pinned to an exact version. `Sources/sk` is the command, and `Bundle/agents` holds the hooks. [How the status works](docs/agents.md#how-the-status-works) explains the way from an agent to the sidebar.

## Test

```bash
scripts/test.sh
```

`scripts/test.sh --filter SplitTreeTests` runs one suite. Six suites run only when asked: `LiveClaudeTests` starts short Haiku sessions with your account, `LiveGeminiTests` a Gemini session, `WindowPictureTests` saves pictures of every sidebar state, `GitPictureTests` of everything about git, `MotionPictureTests` of the way between two states, and `SitePictureTests` draws the pictures of the website. The first lines of each file show the command.

If a change is visible in the window, draw the pictures with `WindowPictureTests` or `GitPictureTests` in light and dark, and keep to [BRAND.md](BRAND.md).

The tests for git work with real repositories in temporary folders, see `GitSandbox`. Folders and a stub stand in for GitHub and GitLab, so no test reads your accounts, your settings of git or your keychain. Keep it that way in new ones.

## Commits

`<type>(<scope>): <subject>`, for example `fix(sidebar): keep the open row in view`. The types are feat, fix, docs, style, refactor, test, chore and perf.

## Website

`site` holds the landing page: plain HTML, CSS and JavaScript without a build step. To see it on your Mac:

```bash
python3 -m http.server 8741 --bind 127.0.0.1 --directory site
```

The window pictures come from the real app with made-up projects and sessions. Draw them again when the window changes:

```bash
SITE_PICTURES="$PWD/site/images" scripts/test.sh --filter SitePictureTests
```

- `window-*` is the first picture, and `scene-2-*` and `scene-3-*` are the later states of its sidebar.
- `width-*` is the same window every 50 points, for the one that visitors drag.
- The lines beside the window end at the sidebar rows. If the rows move, correct `ROWS` and `SCENES` in `site/skein.js`.
- `git-*` is the panel for Git with the changes of the first project, and `git-narrow-*` its list alone, for phones. The list is there first, and the file opens as the page scrolls. If the list gets another width, correct `LIST_SHARE`.
- The line of "Allow Bash?" runs on to the coral line in `icon.png`. If the icon changes, correct `TILE`.
- `social.png` is a picture of the page itself, 1200 by 630, for link previews.

Everything that moves must stop with "Pause motion" and under reduced motion, in its last state.

The page is live at https://skein.synode.dev, as static assets on Cloudflare Workers. The account and the domain are in `wrangler.jsonc`. The maintainer deploys a change with:

```bash
pnpm dlx wrangler@4 deploy
```

## Release

People install the finished app with Homebrew, from the formula in [homebrew-tap](https://github.com/benklingeler/homebrew-tap/blob/main/Formula/skein.rb). For a new version, the maintainer raises `CFBundleShortVersionString` and `CFBundleVersion` in `Bundle/Info.plist`, commits, and packs the app:

```bash
scripts/release.sh
```

This builds `build/Skein-<version>.tar.gz` for Apple silicon and Intel, and prints its checksum. Then:

1. Push the commit, and publish the file: `gh release create v<version> build/Skein-<version>.tar.gz --generate-notes`.
2. Put the new address and checksum into the formula.
3. Run `brew update && brew upgrade skein && brew test skein`.

The app has no signature of an Apple developer account. Homebrew does not mark what a formula downloads as coming from the internet, so macOS opens it. A DMG or a cask needs that signature and Apple's notarization first.

## Icon and banner

`scripts/icon.sh` draws the app icon and `node scripts/banner.mjs` the lines at the top of the README. Both use the geometry of [Mark.swift](scripts/icon/Mark.swift).
