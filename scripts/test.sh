#!/bin/sh
# Runs the tests. Arguments go to "swift test", for example --filter SplitTreeTests.
# Without --disable-keychain the engine download can hang on a hidden keychain question for github.com.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh
# All at once are hardly faster, and leave no room for anything else on the Mac.
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="${SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH:-6}"
exec xcrun swift test --disable-keychain "$@"
