#!/bin/bash
# Every automated test. Takes a few minutes. usage: tests/run_all.sh [song.ogg of 30 s or more]
cd "$(dirname "$0")/.."
run() { # name, then godot arguments
  local out; out=$(timeout 200 godot --headless --xr-mode off --path . "${@:2}" 2>&1)
  # Judge by the RESULT line; a script error or no result at all is a failure too.
  if grep -q "RESULT PASS" <<<"$out" && ! grep -q "SCRIPT ERROR" <<<"$out"; then echo "ok    $1"
  else echo "FAIL  $1"; grep -E "FAIL|ERROR|RESULT" <<<"$out" | head -5; fi
}
run chart -s res://tests/chart_test.gd -- "$@" &
run timing -s res://tests/timing_test.gd &
run hands -s res://tests/xr_hands_test.gd &
run neck_follow --fixed-fps 72 -s res://tests/neck_follow_test.gd &
wait
for batch in "0 right|1 right|2 right|3 right" "0 mic|1 mic|2 mic|3 mic" "0 held|1 held|2 held|2 micheld" "0 wrong|1 wrong|0 slow|1 slow" "0 late|1 late|2 late|4 right" "0 gaps|2 gaps|0 delay|4 late"; do
  while read -r song how; do run "listen $song $how" -s res://tests/listening_test.gd -- "$song" "$how" & done < <(tr '|' '\n' <<<"$batch")
  wait
done
