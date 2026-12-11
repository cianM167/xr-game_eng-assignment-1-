use godot::prelude::*;

mod analysis;
mod input;

struct GuitarAudio;

// Entry point Godot looks up (symbol `gdext_rust_init`, see guitar_audio.gdextension).
// Every #[derive(GodotClass)] in the crate is registered automatically.
#[gdextension]
unsafe impl ExtensionLibrary for GuitarAudio {}
