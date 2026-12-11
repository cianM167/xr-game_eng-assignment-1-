#!/bin/bash
# Copy the desktop song folder to a connected headset. Then poke "Refresh songs" in the game.
set -euo pipefail
songs=${1:-$HOME/.local/share/godot/app_userdata/guitar_learning/songs}
to=/sdcard/Android/data/org.guitarlearning.app/files/songs
[ -n "$(ls -A "$songs" 2>/dev/null)" ] || { echo "No songs in $songs"; exit 1; }
adb get-state >/dev/null || { echo "No headset connected"; exit 1; }
adb push --sync "$songs"/. "$to"/
echo "On the headset:"; adb shell "ls $to"
