#!/bin/sh
# Runs the tests. Arguments go to "swift test", for example --filter SplitTreeTests.
# Without --disable-keychain the engine download can hang on a hidden keychain question for github.com.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh
# All at once are hardly faster, and leave no room for anything else on the Mac.
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="${SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH:-6}"
if [ $# -gt 0 ]; then exec xcrun swift test --disable-keychain "$@"; fi
# The programs in these tests print without a pause and keep the main thread busy, which all tests share. Beside them,
# the others run out of time.
flood=ClosedTerminalTests
status=0
xcrun swift test --disable-keychain --skip "$flood" || status=$?
xcrun swift test --disable-keychain --filter "$flood" || status=$?
exit "$status"
