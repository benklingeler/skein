#!/bin/sh
# Builds a signed "build/Terminal Prototype.app".
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh

xcrun swift build -c release --disable-keychain

# Assemble in a fresh folder so files dropped from the app never linger, then swap it in.
app="build/Terminal Prototype.app"
stage=$(mktemp -d "${TMPDIR:-/tmp}/terminal-prototype.XXXXXX")/"Terminal Prototype.app"
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources" build
cp .build/release/TerminalPrototype "$stage/Contents/MacOS/"
cp Bundle/Info.plist "$stage/Contents/Info.plist"
# Ghostty's terminal description and shell integration.
cp -R .build/release/GhosttyKit_GhosttyTerminal.bundle "$stage/Contents/Resources/"
plutil -lint -s "$stage/Contents/Info.plist"

identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"$/\1/p' | head -1)
codesign --force --sign "${identity:--}" "$stage"
codesign --verify --strict "$stage"

[ ! -e "$app" ] || mv "$app" "$(dirname "$stage")/previous.app"
mv "$stage" "$app"
echo "$app"
