# Project: Rocksmith-style guitar game in XR (Godot 4)

## What this is
An XR recreation of an open-source Rocksmith clone (reference: mikeoliphant/ChartPlayer + OpenSongChart format), built in Godot 4. The player holds a real electric guitar, sees it through passthrough, and plays along to a 3D note highway anchored in space. Audio input is analysed in real time to verify notes and chords.

Hobby project. Target: Quest 2.

## Repo layout
- `godot/` — Godot 4 project (GDScript). XR, note highway, UI, song select.
- `rust/` — gdext (godot-rust) GDExtension crate. Audio I/O, DSP, note verification, time-stretch FFI.
- `tools/` — offline converter: PSARC -> OpenSongChart JSON + ogg.

## Tech stack
- Godot 4, OpenXR (core), godot_openxr_vendors (passthrough, spatial anchors, hand tracking), godot-xr-tools (UI/interaction)
- Rust via gdext. Audio input: cpal (desktop), oboe-rs (Android/Quest)
- Pitch: `pitch-detection` crate (McLeod/YIN) for single notes
- Chords: chroma/CQT template matching against the chart's expected notes (verification, not transcription)
- Time-stretch/pitch-shift: signalsmith-stretch (FFI); offline for retuning, live for slowdown
- Song audio: Rocksmith .wem converted offline with vgmstream -> ogg
- No C# (Godot C# on Android is experimental)

## Key design rules
- Song/chart content is never committed. Load it from a user directory at runtime.
- Sync note timing to the audio clock (`AudioServer.get_time_since_last_mix()` + output latency), never frame delta.
- Render highway gems with MultiMeshInstance3D.
- Hot audio path (callback thread): no allocations, no locks. Use ring buffers to hand data to the main thread.
- Keep the gdext API surface small: Godot calls in, Rust emits signals or exposes polled state.
- Chart format = OpenSongChart (JSON), reimplemented in Rust/GDScript, not the C# library.

## How I want you to work
- I'm comfortable with Rust and systems programming; I'm newer to Godot/XR. Explain Godot-specific stuff, skip Rust basics.
- Be terse and direct. Show concrete code.
- Prefer showing me diffs/snippets to transcribe myself over editing files directly, unless I say "just do it". I learn better that way.
- Work incrementally: smallest runnable step first, then build on it.
- Flag anything that'll break on Quest (perf, Android audio, permissions) early.

## Current status
<fill in: e.g. "empty Godot project, nothing implemented yet">
