#!/bin/sh
# Builds a signed build/Skein.app. "bundle.sh test" builds build/SkeinTest.app instead: an app with an ID
# and data of its own that runs beside Skein, to try a change. "bundle.sh release" builds build/release/Skein.app
# for other Macs, see release.sh.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh

name=Skein folder=build
case "${1-}" in
    "") set -- ;;
    test) name=SkeinTest; set -- ;;
    release) folder=build/release; set -- --arch arm64 --arch x86_64 ;;
    *) echo "Usage: scripts/bundle.sh [test|release]" >&2; exit 1 ;;
esac

xcrun swift build -c release --disable-keychain "$@"
products=$(xcrun swift build -c release --show-bin-path "$@")

# Assemble in a fresh folder so files dropped from the app never linger, then swap it in.
app=$folder/$name.app
stage=$(mktemp -d "${TMPDIR:-/tmp}/skein.XXXXXX")/$name.app
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources" "$folder"
cp "$products/TerminalPrototype" "$products/sk" "$stage/Contents/MacOS/"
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
# What the terminals add to zsh, bash and fish.
cp -R Bundle/shell "$stage/Contents/Resources/"
# Ghostty's terminal description and shell integration.
cp -R "$products/GhosttyKit_GhosttyTerminal.bundle" "$stage/Contents/Resources/"
plutil -lint -s "$stage/Contents/Info.plist"

# The debug records name the folders of the Mac that built it, and only help there.
[ "$folder" != build/release ] || strip -S "$stage/Contents/MacOS/TerminalPrototype" "$stage/Contents/MacOS/sk"

# A development certificate only counts on the Mac of its owner and names their Apple account, so a release has none.
[ "$folder" = build/release ] ||
    identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"$/\1/p' | head -1)
codesign --force --sign "${identity:--}" "$stage/Contents/MacOS/sk"
codesign --force --sign "${identity:--}" "$stage"
codesign --verify --strict "$stage"

[ ! -e "$app" ] || mv "$app" "$(dirname "$stage")/previous.app"
mv "$stage" "$app"
echo "$app"
