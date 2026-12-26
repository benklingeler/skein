#!/bin/sh
# Prepares a fresh clone: turns on the Git hooks and downloads the engine. Safe to run again.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh

[ -d "$DEVELOPER_DIR" ] || { echo "Xcode is missing at $DEVELOPER_DIR. Skein is built with $(cat .xcode-version)." >&2; exit 1; }
git config core.hooksPath .githooks
xcrun swift package --disable-keychain --force-resolved-versions resolve

for tool in gitleaks shellcheck; do
    command -v "$tool" >/dev/null || echo "$tool is missing, for the hooks and scripts/check.sh: brew install $tool" >&2
done
