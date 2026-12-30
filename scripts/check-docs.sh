#!/bin/sh
# Fails if a document links to a file that is gone, or names a path, a Swift file or a test suite of this repository
# that is gone.
set -eu
cd "$(dirname "$0")/.."

dead=$(
    for document in *.md docs/*.md; do
        # Its older parts name what existed then.
        [ "$document" != CHANGELOG.md ] || continue
        folder=$(dirname "$document")

        { grep -oE '\]\([^) ]+\)' "$document" | sed -e 's/^](//' -e 's/)$//'
          grep -oE '(src|srcset|href)="[^" ]+"' "$document" | sed -e 's/^[a-z]*="//' -e 's/"$//'
        } | grep -vE '^([a-z][a-z0-9+.-]*:|#|/)' | sed 's/[#?].*//' | sort -u | while read -r target; do
            [ -e "$folder/$target" ] || echo "$document: $target"
        done || true

        # Paths in code, if their first folder is one of this repository. What Git ignores comes from a build.
        grep -oE '(^|[` ])\.?[A-Za-z][A-Za-z0-9_-]*(/[A-Za-z0-9_.-]*[A-Za-z0-9_-])+' "$document" | tr -d '` ' | sort -u |
            while read -r path; do
                [ -d "${path%%/*}" ] || continue
                [ -e "$path" ] || git check-ignore -q "$path" || echo "$document: $path"
            done || true

        # A Swift file or a suite by its name alone.
        grep -oE '[A-Za-z0-9+]+(\.swift|Tests)\b' "$document" | sort -u | while read -r name; do
            [ -d "Tests/$name" ] || [ -n "$(git ls-files --cached --others --exclude-standard "*/$name" "*/$name.swift")" ] ||
                git grep --untracked -qwE "(struct|class) $name" -- Tests || echo "$document: $name"
        done || true
    done
)
[ -z "$dead" ] || { printf 'Gone, but still in the documents:\n%s\n' "$dead" >&2; exit 1; }
echo "Documents: ok"
