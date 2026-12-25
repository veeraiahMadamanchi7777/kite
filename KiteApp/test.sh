#!/bin/sh
# Builds Kite and runs its screen tests on a simulator: ./test.sh SIMULATOR-ID [TEST-CLASS]
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")" && xcodegen -q && exec xcodebuild test -project Kite.xcodeproj -scheme Kite \
  -destination "id=$1" ${2:+-only-testing:KiteUITests/$2} -derivedDataPath build/dd -parallel-testing-enabled NO
