# Development

## What you need

- Godot 4.7 (not the .NET version)
- Rust, with [gdext](https://github.com/godot-rust/gdext) fetched by cargo
- For the Quest: `adb`, and the Android toolchain

The build scripts use `rb`, which runs cargo on a second machine called `buildbox` over SSH. Without one,
run `cargo build --release` in `rust/` and copy `libguitar_audio.so` to `guitar-learning/bin/`.

## Run on the desktop

    rust/build.sh release                                # first, and after changing rust/
    godot --xr-mode off --path guitar-learning

Use the release build: the analysis is slow without optimisation. To use songs from somewhere else, add
`-- --songs=/path/to/songs`.

## Build for the Quest 2

Once: turn on developer mode for the headset in the Meta Horizon phone app, connect USB, accept "Allow USB
debugging" inside the headset, and turn on hand tracking in its settings.

    guitar-learning/build_quest.sh       # builds, and installs if a headset is connected
    guitar-learning/push_songs.sh        # copies your songs over
    adb logcat -s godot                  # messages from the running app

`build_quest.sh` expects the Android SDK, NDK, JDK, Godot and the OpenXR vendors plugin in
`~/quest-toolchain` on the buildbox. Downloads go through a proxy there limited to 2 MB/s.

## Tests

    guitar-learning/tests/run_all.sh     # about 5 minutes
    cd rust && rb cargo test             # the analysis alone

| Test | Checks |
|---|---|
| `chart_test.gd` | song loading, levels, clock |
| `timing_test.gd` | calibration, bend shapes |
| `listening_test.gd` | a synthetic guitar played through the real detection |
| `xr_hands_test.gd` | matching, menus, placing, with simulated hands |
| `neck_follow_test.gd` | following the neck |

`listening_test.gd` takes an exercise number and a way of playing it: `right`, `late`, `gaps` (notes left
out), `wrong`, `held`, `mic` (noisy), `slow`, `delay`. For example:

    godot --headless --xr-mode off --path guitar-learning -s res://tests/listening_test.gd -- 4 late

They use a simulated guitar and simulated hands. Real strings, rooms and tracking still need trying out.

## Looking into missed notes

Finishing a song or section writes `user://last_run.csv`:

    time,expected,verdict,offset_ms,heard,match,level

`expected` and `heard` are MIDI note numbers (`heard` is -1 for nothing), `match` is the chord score and
`offset_ms` is how late you were. The first line has the latency in use and the one that would fit best.

On Linux it's in `~/.local/share/godot/app_userdata/guitar_learning/`. From the headset:

    adb shell run-as org.guitarlearning.app cat files/last_run.csv

What to look for:

- Best fit far from the latency: calibrate.
- Mostly `silent`: plucks aren't detected, so look at the level and `ONSET_SCORE` in `analysis.rs`.
- Mostly `wrong` with `heard` a constant distance off: tuning.
- Mostly `wrong` with `heard` all over the place: the song is leaking into the microphone.

## Rules of the code

- Never commit songs or charts.
- Time comes from `Highway.song_time()`, never from adding up frame times.
- No allocation or locks in the audio callback.
- Anything there can be many of goes in a `MultiMesh`.
- Keep the Rust API small: Godot calls `update()` and reads values.
