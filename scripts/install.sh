#!/bin/zsh
# Builds a Release Liner.app and installs it into /Applications, then launches it.
# Usage: scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="app.liner.Liner"
SRC="build/Build/Products/Release/Liner.app"
DEST="/Applications/Liner.app"

scripts/build.sh Release

# Only ever replace an existing /Applications/Liner.app if it really is Liner.
if [[ -e "$DEST" ]]; then
  existing=$(defaults read "$DEST/Contents/Info.plist" CFBundleIdentifier 2>/dev/null || echo "unknown")
  if [[ "$existing" != "$BUNDLE_ID" ]]; then
    echo "Refusing to replace $DEST: it belongs to '$existing', not $BUNDLE_ID." >&2
    exit 1
  fi
fi

# Quit any running copy (Debug build, an older install, ...) and wait for it to exit.
if pgrep -x Liner >/dev/null; then
  pkill -x Liner || true
  for _ in {1..50}; do pgrep -x Liner >/dev/null || break; sleep 0.1; done
fi

rm -rf "$DEST"
ditto "$SRC" "$DEST"
echo "Installed $DEST ($(defaults read "$DEST/Contents/Info.plist" CFBundleShortVersionString))"

if [[ -e "$HOME/Applications/Liner.app" ]]; then
  echo "Note: an older copy exists at ~/Applications/Liner.app; you can delete it: rm -rf ~/Applications/Liner.app"
fi

open "$DEST"
echo "Liner is running. macOS will ask once more for permission to control Spotify (new signature): click Allow."
