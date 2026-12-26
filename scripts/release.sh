#!/bin/sh
# Packs Skein for other Macs: build/Skein-<version>.tar.gz, for Apple silicon and Intel, and build/SHA256SUMS.
# The version comes from Bundle/Info.plist. The workflow "release" runs this, and publish-release.sh after it.
set -e
cd "$(dirname "$0")/.."

[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first, so that the tag has what is in the app." >&2; exit 1; }

version=$(plutil -extract CFBundleShortVersionString raw Bundle/Info.plist)
archive=build/Skein-$version.tar.gz
scripts/bundle.sh release

if grep -rqF "$HOME" build/release/Skein.app; then
    echo "The app contains paths of your home folder:" >&2
    grep -rlF "$HOME" build/release/Skein.app >&2
    exit 1
fi
# The command inside starts and answers.
build/release/Skein.app/Contents/MacOS/sk --help | grep -q "sk status"

# Without the name of the user who packs it, and without the extended attributes of this Mac.
tar --uid 0 --gid 0 --uname "" --gname "" --no-xattrs --no-mac-metadata \
    -czf "$archive" -C build/release Skein.app -C ../.. LICENSE
cd build
shasum -a 256 "$(basename "$archive")" > SHA256SUMS
cat SHA256SUMS
