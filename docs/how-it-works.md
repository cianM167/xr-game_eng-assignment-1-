# How it works

The game is a Godot project (`guitar-learning/`, GDScript) plus a Rust library (`rust/`) that listens to
the guitar. Godot draws, keeps time and judges; Rust turns sound into pitches, plucks and chord scores.

```
microphone ─> audio thread ─> ring buffer ─> analysis ─> NoteJudge ─> Highway and its layers
              (Rust)                         (Rust)      (compares with the chart)
```

## Listening (Rust)

| File | Does |
|---|---|
| `capture.rs` | desktop microphone, through cpal |
| `capture_android.rs` | Quest microphone, through AAudio. Asks for the unprocessed signal: the normal one filters out ringing strings as noise |
| `input.rs` | the `AudioInput` class Godot sees |
| `analysis.rs` | the actual detection. Knows nothing of Godot or devices, so it's unit tested |

The audio callback only copies samples into a lock-free ring buffer. It never allocates or locks, since
a late callback means lost sound. Analysis runs on the main thread, when `update()` is called each frame.

It measures three things:

- **Pluck** (`onsets`, `onset_age`): a sudden rise across frequency bands, looked for every 512 samples
  (about 11 ms). A noise gate adapts to the room.
- **Pitch** (`pitch_hz`): McLeod pitch detection over 2048 samples, 4096 for low notes.
- **Chord match** (`chord_match`): how well the last 8192 samples (170 ms) fit the notes the chart
  expects. It checks for a given chord; it doesn't work out which chord you played.

## Keeping time (`highway.gd`)

`song_time()` is the one clock everything uses. It follows what is *audible*: playback position, plus
time since the last mix, minus the output latency. That value is jittery, so the clock runs on the
system timer and is steered gently towards it. It never counts frames, so a dropped frame can't shift it.

`NoteJudge.input_latency` is the remaining delay between you hearing the song and the game hearing you.
`Calibrator` measures it by playing clicks and timing when they come back through the microphone. The
clicks are unevenly spaced so that one can't be mistaken for the next.

## Judging (`note_judge.gd`)

Notes struck together form a *group*. A group is hit when both are true:

1. **There was a pluck** within 150 ms of it. Hammer-ons and pull-offs only need the pitch to change.
2. **It sounds right**: the pitch is within 60 cents in any octave, or the chord matches.

Some details matter more than they look:

- The pitch of a note is known some time after its pluck. A pluck that was in time gets 130 ms more to
  show its pitch (chords 240 ms), and the score uses the time of the pluck.
- Each pluck counts once. If you leave a note out, the next pluck belongs to the next note.
- For bends and slides, any pitch between start and end is accepted, since it's moving.
- Palm mutes are short and dull, so they need a lower chord score.

`best_latency()` tries every delay from 0 to 400 ms and returns the one where the plucks fit the chart
best, or nothing if there's no clear winner. It uses all plucks, so it works even if nothing was hit.

## Drawing

`Highway` holds the chart, clock and measurements. Each child node draws one layer from it:

| Layer | Draws |
|---|---|
| `Frame`, `Beats` | strings, frets, beat lines |
| `Gems`, `Sustains`, `Labels` | notes, tails, fret numbers |
| `Bends` | bend arrows, the live gauge, the result |
| `Flash`, `Sparks`, `History` | feedback |
| `Handles` | the yellow corners while placing |

Most layers are one `MultiMeshInstance3D`: Godot's way to draw many copies of a mesh in a single draw
call. That matters on the Quest 2, which has to draw everything twice (once per eye) 72 times a second.

Space: x is along the neck with real fret spacing, y is across the strings, and notes come from -z.
Because the spacing is real, scaling it to your neck length makes it line up with the real frets.

## XR

`main.gd` uses OpenXR if a headset is there and the flat camera and menu if not.

| Script | Does |
|---|---|
| `xr_hand.gd` | one interface for a tracked hand or a controller |
| `highway_placer.gd`, `placement_handles.gd` | position, size, fixed place |
| `neck_matcher.gd`, `neck_guide.gd` | finding the nut and 12th fret with a fingertip |
| `neck_follower.gd` | following the fretting hand |
| `guitar_controller.gd` | locking to a controller on the guitar |
| `room_menu.gd`, `xr_panel.gd`, `xr_song_panel.gd`, `poke_button.gd` | the menus |
| `finger_coach.gd` | experimental: comments on which finger you fret with |

## Songs (`chart.gd`, `song_library.gd`)

A song folder has `song.json` (title, parts, tuning), `arrangement.json` (beats), one JSON file per part,
and the audio. `Chart` reads them into plain note dictionaries. `SongLibrary` finds them in `user://songs`
(Godot's per-app data folder) or, on the headset, in
`/sdcard/Android/data/org.guitarlearning.app/files/songs`, which a PC can reach over USB.

Bends come from `CentsOffsets`: points of absolute song time and cents above the fretted pitch.

## Known limits

- The microphone also hears the song if it plays through speakers.
- It can't tell the same pitch on different strings apart, and it accepts the wrong octave.
- A chord can pass with a string missing or wrong if the rest is strong.
- Bends are measured for single notes only and don't affect the score.
- The Quest 2 can't reliably see a fretting hand behind a guitar neck.
