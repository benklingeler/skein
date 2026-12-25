#!/bin/sh
# Builds a signed build/Skein.app. "bundle.sh test" builds build/SkeinTest.app instead: an app with an ID
# and data of its own that runs beside Skein, to try a change.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh

case "${1-}" in
    "") name=Skein ;;
    test) name=SkeinTest ;;
    *) echo "Usage: scripts/bundle.sh [test]" >&2; exit 1 ;;
esac

xcrun swift build -c release --disable-keychain

# Assemble in a fresh folder so files dropped from the app never linger, then swap it in.
app=build/$name.app
stage=$(mktemp -d "${TMPDIR:-/tmp}/skein.XXXXXX")/$name.app
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources" build
cp .build/release/TerminalPrototype .build/release/sk "$stage/Contents/MacOS/"
cp Bundle/Info.plist "$stage/Contents/Info.plist"
if [ "$name" = SkeinTest ]; then
    plutil -replace CFBundleIdentifier -string dev.synode.skein.test "$stage/Contents/Info.plist"
    plutil -replace CFBundleName -string "$name" "$stage/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "$name" "$stage/Contents/Info.plist"
    # Otherwise the Finder would offer the services of both apps, under the same names.
    plutil -remove NSServices "$stage/Contents/Info.plist"
fi
cp Bundle/AppIcon.icns Bundle/Credits.html "$stage/Contents/Resources/"
# The hooks and the skill for Claude Code and other agents, which "sk install" makes known to them.
cp -R Bundle/agents "$stage/Contents/Resources/"
# What the terminals add to the line editor of zsh.
cp -R Bundle/shell "$stage/Contents/Resources/"
# Ghostty's terminal description and shell integration.
cp -R .build/release/GhosttyKit_GhosttyTerminal.bundle "$stage/Contents/Resources/"
plutil -lint -s "$stage/Contents/Info.plist"

identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"$/\1/p' | head -1)
codesign --force --sign "${identity:--}" "$stage/Contents/MacOS/sk"
codesign --force --sign "${identity:--}" "$stage"
codesign --verify --strict "$stage"

[ ! -e "$app" ] || mv "$app" "$(dirname "$stage")/previous.app"
mv "$stage" "$app"
echo "$app"
