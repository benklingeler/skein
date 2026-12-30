# Runbook

| | |
| --- | --- |
| App | [Releases on GitHub](https://github.com/benklingeler/skein/releases), installed with the formula in [homebrew-tap](https://github.com/benklingeler/homebrew-tap/blob/main/Formula/skein.rb) |
| Website | <https://skein.synode.dev>, static files on Cloudflare Workers. Account and domain are in `wrangler.jsonc` |
| Version | About Skein in the Skein menu |
| Logs | On the Mac of the user: Console, process `Skein`. No log reaches the maintainer |
| Secrets | None in the repository. The release uses the token of its workflow, the website the Cloudflare sign-in of the maintainer |
| Ask | [benklingeler](https://github.com/benklingeler) |

## Release the app

1. `scripts/check.sh` passes on `main`, and the working copy is clean.
2. Run `scripts/prepare-release.sh`. It works out the version from the commits and writes `CHANGELOG.md` and `Bundle/Info.plist` on a branch of its own. It needs [git-cliff](https://git-cliff.org) or uv.
3. Read the new part of the changelog and correct it if needed. It becomes the text of the release.
4. Push the branch, open a pull request and merge it. The workflow `release` packs the app for Apple silicon and Intel, and publishes tag, archive, checksum and attestation.
5. Put the new address and the checksum from `SHA256SUMS` into the formula in homebrew-tap, and push it.
6. Quit Skein and check the result:

```bash
brew update && brew upgrade skein && brew test skein
```

The attestation shows that the archive comes from this repository:

```bash
gh attestation verify Skein-<version>.tar.gz --repo benklingeler/skein
```

The app has no signature of an Apple developer account. Homebrew does not mark what a formula downloads as coming from the internet, so macOS opens it. A DMG or a cask needs that signature and Apple's notarization first.

### Without the workflow

On a Mac, with the merged release on `main` and `gh` signed in. A release made this way has no attestation:

```bash
scripts/release.sh
scripts/publish-release.sh
```

## Deploy the website

A merge does not deploy `site`. With [Deno](https://deno.com), on an up-to-date `main`:

```bash
deno x wrangler@4 deploy
```

Then open <https://skein.synode.dev> and look for the change.

## Go back

**App:** put the address and checksum of the last good version back into the formula. That helps new installs only, because Homebrew does not go back to a lower version by itself. Whoever has the bad version runs `brew reinstall skein`. A fixed version with a higher number is better. Keep the bad release, but say in its text what is wrong.

**Website:** deploy the last good commit again:

```bash
git switch --detach <commit>
deno x wrangler@4 deploy
git switch main
```

## When something breaks

| Sign | Likely cause | What to do |
| --- | --- | --- |
| A build stops at `@State` because a macro is missing | The Command Line Tools are in use, not Xcode | Build with the scripts, or set `DEVELOPER_DIR` to your Xcode |
| The download of the engine hangs | A hidden keychain question for github.com | Use the scripts, which turn it off |
| `scripts/release.sh` names files with paths of your home folder | A dependency writes its build path into the app | Look at the files it lists. The app must not hold local paths |
| The workflow finds no Xcode | The image no longer has the version in `.xcode-version` | Raise it to one that the [image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) has |
| The release fails with no part for the version | `CHANGELOG.md` and `Info.plist` name different versions | Use `scripts/prepare-release.sh` instead of editing the version by hand |
| `brew upgrade skein` finds nothing new | The formula still has the old version | Do step 5 |
| An agent shows no status | Its hooks are missing, or Codex waits for you to allow them | Run `sk install`, see [docs/agents.md](docs/agents.md) |
