#!/bin/sh
# Links the sk command of build/Skein.app into ~/.local/bin. A new build needs no new link.
set -e
cd "$(dirname "$0")/.."
program="$PWD/build/Skein.app/Contents/MacOS/sk"
link="$HOME/.local/bin/sk"

[ -x "$program" ] || { echo "Run scripts/bundle.sh first." >&2; exit 1; }
if [ -e "$link" ] || [ -L "$link" ]; then
    [ "$(readlink "$link")" = "$program" ] || { echo "$link exists and is something else." >&2; exit 1; }
else
    mkdir -p "$(dirname "$link")"
    ln -s "$program" "$link"
fi
echo "$link"
