# shellcheck shell=sh
# Sourced by the other scripts. Uses Xcode's toolchain for this project only: the Command Line Tools
# lack the SwiftUI macro plugin that @State needs.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
