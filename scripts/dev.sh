#!/bin/sh
# Builds SkeinTest, an app with data of its own, and opens it beside Skein. Quit a SkeinTest that still runs first.
set -e
cd "$(dirname "$0")/.."
scripts/bundle.sh test
open build/SkeinTest.app
