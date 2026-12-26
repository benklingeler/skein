#!/bin/sh
# Prepares a release on a branch of its own: next version, changelog, Info.plist. Publishes nothing.
set -eu
cd "$(dirname "$0")/.."

cliff() {
    if command -v git-cliff >/dev/null; then
        git-cliff --offline "$@"
    else
        uvx --quiet --from git-cliff==2.14.2 git-cliff --offline "$@"
    fi
}

# Writes the value ($2) that belongs to a key ($1) in Info.plist. plutil would sort the whole file.
set_plist() {
    sed "/<key>$1</{n;s/>[^<]*</>$2</;}" Bundle/Info.plist > "$copy"
    cat "$copy" > Bundle/Info.plist
    [ "$(plutil -extract "$1" raw Bundle/Info.plist)" = "$2" ] || { echo "$1 could not be set in Info.plist" >&2; exit 1; }
}

command -v git-cliff >/dev/null || command -v uvx >/dev/null ||
    { echo "git-cliff is missing. Install it with: brew install git-cliff" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash your changes first." >&2; exit 1; }
git fetch --quiet --tags

changes=$(cliff --unreleased --strip all 2>/dev/null)
if ! printf '%s\n' "$changes" | grep -q '^- '; then
    echo "Nothing to release: no feat, fix, perf, revert or breaking change in the app since the last tag."
    exit 0
fi

tag=$(cliff --bumped-version 2>/dev/null)
version=${tag#v}
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "Not a version with three numbers: $tag" >&2; exit 1; }
build=$(($(plutil -extract CFBundleVersion raw Bundle/Info.plist) + 1))

copy=$(mktemp)
trap 'rm -f "$copy"' EXIT
git switch --quiet --create "release/v$version"
cliff --unreleased --tag "v$version" --prepend CHANGELOG.md 2>/dev/null
set_plist CFBundleShortVersionString "$version"
set_plist CFBundleVersion "$build"
git add CHANGELOG.md Bundle/Info.plist
git commit --quiet -m "chore(release): v$version"

echo "Version $version is ready on the branch release/v$version. Read CHANGELOG.md, then:"
echo "  git push -u origin release/v$version"
echo "and open a pull request. The merge publishes it."
