#!/bin/zsh
# Builds Liner with xcodebuild.
# Conda's "base" env exports LD/CC/CXX/CFLAGS/LDFLAGS, which xcodebuild treats as
# build settings (it then links with Conda's ld and fails). Strip them for this build only.
# Usage: scripts/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
scripts/check-applescript.sh
mkdir -p build
env -u LD -u CC -u CXX -u CPP -u CFLAGS -u CXXFLAGS -u CPPFLAGS -u LDFLAGS \
  xcodebuild -project Liner.xcodeproj -scheme Liner -configuration "$CONFIG" \
  -derivedDataPath build build > "build/last-build-$CONFIG.log" 2>&1 && rc=0 || rc=$?
grep -E "error:|warning:" "build/last-build-$CONFIG.log" | grep -v -E "DVTPlugIn|appintents" | sort -u || true
if [[ $rc -eq 0 ]]; then
  echo "BUILD SUCCEEDED → build/Build/Products/$CONFIG/Liner.app"
else
  echo "BUILD FAILED (exit $rc) — see build/last-build-$CONFIG.log"
  exit $rc
fi
