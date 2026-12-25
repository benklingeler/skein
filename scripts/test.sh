#!/bin/sh
# Runs the tests. Arguments go to "swift test", for example --filter SplitTreeTests.
# Without --disable-keychain the engine download can hang on a hidden keychain question for github.com.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh
exec xcrun swift test --disable-keychain "$@"
