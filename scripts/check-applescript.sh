#!/bin/zsh
# Compiles Liner's embedded AppleScripts with osacompile so syntax errors fail the
# build instead of surfacing at runtime. Compiling reads Spotify's dictionary from
# disk only; it sends no Apple Events and needs no permission.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC=Liner/Spotify/SpotifyController.swift
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# State script: the text between `static let stateScript = """` and the closing `"""`.
awk '/static let stateScript = """/{f=1;next} f&&/^[[:space:]]*"""/{exit} f' "$SRC" > "$TMP/state.applescript"
[[ -s "$TMP/state.applescript" ]] || { echo "check-applescript: couldn't extract stateScript from $SRC"; exit 1; }

# Command template, with each command Liner sends.
for cmd in "playpause" "next track" "previous track" "set player position to 42"; do
  cat > "$TMP/cmd.applescript" <<AS
if application id "com.spotify.client" is running then
    with timeout of 3 seconds
        tell application id "com.spotify.client" to $cmd
    end timeout
end if
AS
  osacompile -o "$TMP/cmd.scpt" "$TMP/cmd.applescript" || { echo "check-applescript: command '$cmd' failed to compile"; exit 1; }
done

osacompile -o "$TMP/state.scpt" "$TMP/state.applescript" || { echo "check-applescript: stateScript failed to compile"; exit 1; }
echo "AppleScripts compile OK"
