#!/bin/sh
# Publishes what scripts/release.sh packed: tag and release on GitHub for the version in Info.plist, unless its tag
# exists. Runs in the workflow "release" after a merge, needs gh and GH_TOKEN.
set -eu
cd "$(dirname "$0")/.."

version=$(plutil -extract CFBundleShortVersionString raw Bundle/Info.plist)
tag=v$version
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "Not a version with three numbers: $version" >&2; exit 1; }

# Asks the server, because CI has a copy without tags.
existing=$(git ls-remote --tags origin "refs/tags/$tag")
[ -z "$existing" ] || { echo "$tag exists already, nothing to do."; exit 0; }

archive=build/Skein-$version.tar.gz
(cd build && shasum -a 256 --check SHA256SUMS)
grep -qF "$(basename "$archive")" build/SHA256SUMS || { echo "SHA256SUMS belongs to another version." >&2; exit 1; }

notes=$(mktemp)
trap 'rm -f "$notes"' EXIT
awk -v v="$version" '/^## /{ on = ($2 == v); next } on' CHANGELOG.md > "$notes"
grep -q '^- ' "$notes" || { echo "CHANGELOG.md has no part for $version. Use scripts/prepare-release.sh." >&2; exit 1; }
cat >> "$notes" <<'END'

### Install

```bash
brew install benklingeler/tap/skein
```

`brew upgrade skein` updates it, once the formula has the new version. Use Homebrew instead of downloading the file below. macOS blocks an app that you download in a browser until Apple has checked it, and Skein has not been through that check.
END

gh release create "$tag" --target "$(git rev-parse HEAD)" --title "Skein $version" --notes-file "$notes" \
    "$archive" build/SHA256SUMS
echo "Published $tag"
