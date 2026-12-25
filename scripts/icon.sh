#!/bin/sh
# Draws Bundle/AppIcon.icns and docs/icon.png from the mark in Sources/TerminalPrototype/Brand/Mark.swift.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh

stage=$(mktemp -d "${TMPDIR:-/tmp}/skein-icon.XXXXXX")
xcrun swiftc -o "$stage/icon" Sources/TerminalPrototype/Brand/Mark.swift scripts/icon/main.swift
"$stage/icon" "$stage/AppIcon.iconset"
iconutil -c icns -o Bundle/AppIcon.icns "$stage/AppIcon.iconset"
mkdir -p docs
cp "$stage/AppIcon.iconset/icon_256x256.png" docs/icon.png
echo "$stage/AppIcon.iconset"
