# Guitar Learning

Play a real guitar along to a 3D note highway, on a monitor or through a Quest 2's passthrough.
The game listens through a microphone or audio interface and checks the notes and chords you play.

## Desktop

Open this folder in Godot 4.7 and press F5, or run `godot --xr-mode off --path guitar-learning`.
It uses the system's default audio input. The keys are listed on screen whenever nothing is playing.

Build the Rust library first (and after changing `rust/`): `rust/build.sh release`

## Songs

Songs are folders in [OpenSongChart](https://github.com/mikeoliphant/OpenSongChart) format
(`song.json`, `song.ogg`, ...). They are never part of this repository.

- Desktop: "Open songs folder" in the menu, copy them in, then "Refresh songs".
- Quest: run the app once, then `adb push "My Song" /sdcard/Android/data/org.guitarlearning.app/files/songs/`
  and restart it.

## Quest 2

Once: turn on developer mode for the headset in the Meta Horizon phone app, connect it by USB and
accept "Allow USB debugging" inside the headset. Turn on hand tracking in its settings.

    guitar-learning/build_quest.sh      # builds on the buildbox, installs if a headset is connected
    adb logcat -s godot                 # messages from the running app

The app is under "Unknown Sources" in the headset's app list. The first time, allow the microphone.

1. Poke **Match neck**, then rest that fingertip on the nut, then on the 12th fret.
2. Poke **Tuner** and pluck a string. This also shows whether the microphone hears you.
3. Pick a song on the right and poke **Play**.

## Tests

`guitar-learning/tests/run_all.sh` plays a synthetic guitar through the real note detection, and
checks song loading, hand controls and neck following. `cd rust && rb cargo test` tests the analysis.
