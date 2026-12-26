#!/bin/sh
# Everything that has to pass before a commit: linters, the paths in the documents, and all tests.
set -e
cd "$(dirname "$0")/.."
scripts/lint.sh
scripts/check-docs.sh
scripts/test.sh
