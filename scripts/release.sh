#!/bin/sh
# Packs Skein for other Macs: build/Skein-<version>.tar.gz, for Apple silicon and Intel, and its checksum.
# The version comes from Bundle/Info.plist. CONTRIBUTING.md says how to publish the result.
set -e
cd "$(dirname "$0")/.."

[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first, so that the tag has what is in the app." >&2; exit 1; }

version=$(plutil -extract CFBundleShortVersionString raw Bundle/Info.plist)
archive=build/Skein-$version.tar.gz
scripts/bundle.sh release

# Without the name of the user who packs it, and without the extended attributes of this Mac.
tar --uid 0 --gid 0 --uname "" --gname "" --no-xattrs --no-mac-metadata \
    -czf "$archive" -C build/release Skein.app -C ../.. LICENSE
shasum -a 256 "$archive"
