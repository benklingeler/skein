#!/bin/sh
# Builds a signed build/Skein.app.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh

xcrun swift build -c release --disable-keychain

# Assemble in a fresh folder so files dropped from the app never linger, then swap it in.
app=build/Skein.app
stage=$(mktemp -d "${TMPDIR:-/tmp}/skein.XXXXXX")/Skein.app
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources" build
cp .build/release/TerminalPrototype .build/release/sk "$stage/Contents/MacOS/"
cp Bundle/Info.plist "$stage/Contents/Info.plist"
cp Bundle/AppIcon.icns Bundle/Credits.html "$stage/Contents/Resources/"
# The Claude Code plugin, in a marketplace of its own so it can be installed.
cp -R Bundle/claude "$stage/Contents/Resources/"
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
