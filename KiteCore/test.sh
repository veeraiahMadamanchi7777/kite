#!/bin/sh
# Runs Kite's tests with Xcode, even if it isn't the selected developer directory.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")" && exec swift test "$@"
