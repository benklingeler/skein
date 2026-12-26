#!/bin/sh
# Checks whitespace in all files, the Swift code with swift-format and the scripts with ShellCheck.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh

# Compares with an empty tree, so that every tracked file counts and not only what changed.
git diff --check "$(git hash-object -t tree /dev/null)"

# The code is laid out by hand, so what swift-format says about line breaks and spaces does not count.
layout='\[(AddLines|Indentation|LineLength|RemoveLine|Spacing|TrailingComma)\]'
findings=$(xcrun swift-format lint --recursive --parallel Package.swift Sources Tests scripts 2>&1 | grep -vE "$layout" || true)
[ -z "$findings" ] || { printf '%s\n' "$findings" >&2; exit 1; }

command -v shellcheck >/dev/null || { echo "shellcheck is missing. Install it with: brew install shellcheck" >&2; exit 1; }
shellcheck -x scripts/*.sh .githooks/* Bundle/agents/claude/plugins/skein/bin/sk
echo "Linters: ok"
