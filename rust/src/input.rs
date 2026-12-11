//! Live guitar input: capture -> lock-free ring buffer -> analysis on the main thread.
//!
//! Godot side: `start()`, then `update()` once per frame, then poll the getters.

use godot::prelude::*;
use rtrb::{Consumer, RingBuffer};

use crate::analysis::Analyzer;
use crate::capture;

/// ~0.7 s @ 48 kHz. If the main thread stalls, the callback drops new audio instead of blocking.
const RING: usize = 32768;

#[derive(GodotClass)]
#[class(init, base = Node)]
pub struct AudioInput {
    /// Ignore input quieter than this RMS (0..1 of full scale).
    #[export]
    #[init(val = 0.01)]
    min_rms: f32,
    /// McLeod clarity threshold (0..1). Higher = fewer but more confident detections.
    #[export]
    #[init(val = 0.7)]
    min_clarity: f32,
    /// Bass: use a longer pitch window.
    #[export]
    low_range: bool,

    stream: Option<capture::Stream>,
    consumer: Option<Consumer<f32>>,
    analyzer: Option<Analyzer>,
    device_name: GString,

    base: Base<Node>,
}

#[godot_api]
impl AudioInput {
    /// Names of the available input devices.
    #[func]
    fn list_devices() -> PackedStringArray {
        capture::devices().iter().map(GString::from).collect()
    }

    /// Open an input device by name ("" = system default) and start capturing.
    /// Returns false on failure (reason goes to the Godot output panel).
    #[func]
    fn start(&mut self, device: GString) -> bool {
        self.stop();
        match self.open(&device.to_string()) {
            Ok(()) => true,
            Err(e) => {
                godot_error!("AudioInput: {e}");
                false
            }
        }
    }

    /// No device: audio comes from `push_samples()` instead. For tests.
    #[func]
    fn start_manual(&mut self, sample_rate: i64) {
        self.stop();
        self.device_name = "manual".into();
        self.analyzer = Some(Analyzer::new(sample_rate as u32));
    }

    #[func]
    fn push_samples(&mut self, samples: PackedFloat32Array) {
        if let Some(a) = &mut self.analyzer {
            a.push(samples.as_slice());
        }
    }

    #[func]
    fn stop(&mut self) {
        self.stream = None; // dropping the cpal stream stops the callback
        self.consumer = None;
        self.analyzer = None;
    }

    /// Drain captured audio and re-run detection. Call once per frame.
    #[func]
    fn update(&mut self) {
        if self.stream.as_ref().is_some_and(capture::lost) {
            // Android: a headset or USB interface was plugged in or out. Follow the new default.
            self.stop();
            if let Err(e) = self.open("") {
                godot_error!("AudioInput: {e}");
            }
            return;
        }
        let Some(a) = &mut self.analyzer else { return };
        a.min_rms = self.min_rms;
        a.min_clarity = self.min_clarity;
        a.low_range = self.low_range;
        if let Some(cons) = &mut self.consumer {
            let n = cons.slots();
            if n == 0 {
                return;
            }
            if let Ok(chunk) = cons.read_chunk(n) {
                let (first, second) = chunk.as_slices();
                a.push(first);
                a.push(second);
                chunk.commit_all();
            }
        }
        a.analyze();
    }

    /// Detected fundamental in Hz, or 0 when nothing confident.
    #[func]
    fn pitch_hz(&self) -> f32 {
        self.analyzer.as_ref().map_or(0.0, |a| a.pitch_hz)
    }

    /// Accurate to about a cent, for tuning. Slower to settle than `pitch_hz`.
    #[func]
    fn precise_hz(&self) -> f32 {
        self.analyzer.as_ref().map_or(0.0, |a| a.precise_hz())
    }

    #[func]
    fn clarity(&self) -> f32 {
        self.analyzer.as_ref().map_or(0.0, |a| a.clarity)
    }

    /// RMS of the current window, 0..1.
    #[func]
    fn level(&self) -> f32 {
        self.analyzer.as_ref().map_or(0.0, |a| a.level)
    }

    /// Number of plucks heard since start().
    /// Level a sound must exceed to count; adapts to background noise.
    #[func]
    fn gate(&self) -> f32 {
        self.analyzer.as_ref().map_or(0.0, |a| a.gate)
    }

    #[func]
    fn onsets(&self) -> i64 {
        self.analyzer.as_ref().map_or(0, |a| a.onsets as i64)
    }

    /// Seconds of audio since the last pluck.
    #[func]
    fn onset_age(&self) -> f32 {
        self.analyzer.as_ref().map_or(0.0, |a| a.onset_age())
    }

    /// 0..1: how well the sound fits these MIDI notes. `cents` = song tuning relative to A440.
    #[func]
    fn chord_match(&mut self, midi: PackedInt32Array, cents: f32) -> f32 {
        self.analyzer.as_mut().map_or(0.0, |a| a.chord_match(midi.as_slice(), cents))
    }

    #[func]
    fn sample_rate(&self) -> i64 {
        self.analyzer.as_ref().map_or(0, |a| a.sample_rate() as i64)
    }

    #[func]
    fn device_name(&self) -> GString {
        self.device_name.clone()
    }
}

impl AudioInput {
    fn open(&mut self, wanted: &str) -> Result<(), String> {
        let (prod, cons) = RingBuffer::<f32>::new(RING);
        let opened = capture::open(wanted, prod)?;
        godot_print!("AudioInput: {}", opened.details);
        self.device_name = GString::from(opened.name.as_str());
        self.analyzer = Some(Analyzer::new(opened.sample_rate));
        self.consumer = Some(cons);
        self.stream = Some(opened.stream);
        Ok(())
    }
}
