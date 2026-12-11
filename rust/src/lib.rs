use godot::prelude::*;

mod analysis;
#[cfg_attr(target_os = "android", path = "capture_android.rs")]
mod capture;
mod input;

struct GuitarAudio;

// Entry point Godot looks up (symbol `gdext_rust_init`, see guitar_audio.gdextension).
// Every #[derive(GodotClass)] in the crate is registered automatically.
#[gdextension]
unsafe impl ExtensionLibrary for GuitarAudio {}
