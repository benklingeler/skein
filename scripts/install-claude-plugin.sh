#!/bin/sh
# Installs the Claude Code plugin of build/Skein.app for all your sessions, or removes it with --remove.
# A new build needs no new install, because Claude Code reads the plugin from the app.
set -e
cd "$(dirname "$0")/.."
marketplace="$PWD/build/Skein.app/Contents/Resources/claude"

case "$1" in
--remove)
    claude plugin uninstall skein@skein
    claude plugin marketplace remove skein
    ;;
"")
    [ -d "$marketplace" ] || { echo "Run scripts/bundle.sh first." >&2; exit 1; }
    claude plugin marketplace add "$marketplace"
    claude plugin install skein@skein
    ;;
*)
    echo "Usage: scripts/install-claude-plugin.sh [--remove]" >&2
    exit 1
    ;;
esac
