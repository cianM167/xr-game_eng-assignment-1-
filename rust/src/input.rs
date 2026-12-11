//! Live guitar input: cpal capture -> lock-free ring buffer -> analysis on the main thread.
//!
//! Godot side: `start()`, then `update()` once per frame, then poll the getters.

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, SampleFormat, SizedSample};
use godot::prelude::*;
use rtrb::{Consumer, Producer, RingBuffer};

use crate::analysis::Analyzer;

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

    stream: Option<cpal::Stream>,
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
        let Ok(devices) = cpal::default_host().input_devices() else {
            return PackedStringArray::new();
        };
        devices.filter_map(|d| Some(GString::from(d.description().ok()?.name()))).collect()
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
        let host = cpal::default_host();
        let name_of = |d: &cpal::Device| d.description().map(|d| d.name().to_string()).unwrap_or_default();
        let device = if wanted.is_empty() {
            host.default_input_device().ok_or("no default input device")?
        } else {
            host.input_devices()
                .map_err(|e| e.to_string())?
                .find(|d| name_of(d) == wanted)
                .ok_or_else(|| format!("input device '{wanted}' not found"))?
        };
        let supported = device.default_input_config().map_err(|e| e.to_string())?;
        let config = supported.config();

        let (prod, cons) = RingBuffer::<f32>::new(RING);
        let stream = match supported.sample_format() {
            SampleFormat::F32 => build::<f32>(&device, &config, prod),
            SampleFormat::I16 => build::<i16>(&device, &config, prod),
            SampleFormat::I32 => build::<i32>(&device, &config, prod),
            SampleFormat::U16 => build::<u16>(&device, &config, prod),
            other => return Err(format!("unsupported sample format {other:?}")),
        }
        .map_err(|e| e.to_string())?;
        stream.play().map_err(|e| e.to_string())?;

        let name = name_of(&device);
        godot_print!(
            "AudioInput: '{name}', {} Hz, {} ch, {:?}",
            config.sample_rate,
            config.channels,
            supported.sample_format()
        );
        self.device_name = GString::from(name.as_str());
        self.analyzer = Some(Analyzer::new(config.sample_rate));
        self.consumer = Some(cons);
        self.stream = Some(stream);
        Ok(())
    }
}

/// Build the capture stream. The callback runs on cpal's audio thread: no allocation, no locks.
/// It downmixes to mono and pushes into the ring buffer, dropping samples if it's full.
fn build<T>(
    device: &cpal::Device,
    config: &cpal::StreamConfig,
    mut prod: Producer<f32>,
) -> Result<cpal::Stream, cpal::Error>
where
    T: SizedSample,
    f32: FromSample<T>,
{
    let channels = config.channels as usize;
    let scale = 1.0 / channels as f32;
    device.build_input_stream::<T, _, _>(
        config.clone(),
        move |data: &[T], _: &cpal::InputCallbackInfo| {
            let frames = data.len() / channels;
            let n = frames.min(prod.slots());
            if let Ok(chunk) = prod.write_chunk_uninit(n) {
                chunk.fill_from_iter(
                    data.chunks_exact(channels)
                        .map(|f| f.iter().map(|&s| s.to_sample::<f32>()).sum::<f32>() * scale),
                );
            }
        },
        // Audio thread: don't call into Godot from here.
        |e| eprintln!("AudioInput stream error: {e}"),
        None,
    )
}
