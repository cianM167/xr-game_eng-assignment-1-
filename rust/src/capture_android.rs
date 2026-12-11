//! Quest audio capture: AAudio through the `ndk` crate.
//!
//! Asks for the raw microphone signal. Android's normal path is tuned for speech, and its noise
//! suppression treats a ringing guitar string as noise. Needs the RECORD_AUDIO permission first.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use ndk::audio::{
    AudioCallbackResult, AudioDirection, AudioFormat, AudioInputPreset, AudioPerformanceMode, AudioStream,
    AudioStreamBuilder,
};
use rtrb::Producer;

const SAMPLE_RATE: i32 = 48_000;

pub struct Stream {
    _stream: AudioStream, // dropping it closes the stream
    lost: Arc<AtomicBool>,
}

pub struct Opened {
    pub stream: Stream,
    pub name: String,
    pub sample_rate: u32,
    pub details: String,
}

/// The device went away (something was plugged in or out); open a new stream.
pub fn lost(s: &Stream) -> bool {
    s.lost.load(Ordering::Relaxed)
}

/// Android picks the input itself: the built-in mics, or a USB interface once it's plugged in.
pub fn devices() -> Vec<String> {
    Vec::new()
}

pub fn open(_wanted: &str, mut prod: Producer<f32>) -> Result<Opened, String> {
    let lost = Arc::new(AtomicBool::new(false));
    let lost_flag = lost.clone();
    let stream = AudioStreamBuilder::new()
        .map_err(|e| e.to_string())?
        .direction(AudioDirection::Input)
        .sample_rate(SAMPLE_RATE)
        .channel_count(1)
        .format(AudioFormat::PCM_Float)
        .performance_mode(AudioPerformanceMode::LowLatency)
        .input_preset(AudioInputPreset::Unprocessed)
        // Audio thread: no allocation, no locks. Drops samples if the ring is full.
        .data_callback(Box::new(move |_, data, frames| {
            // SAFETY: AAudio hands us `frames` frames of the format requested above: mono f32.
            let samples = unsafe { std::slice::from_raw_parts(data as *const f32, frames as usize) };
            let n = samples.len().min(prod.slots());
            if let Ok(chunk) = prod.write_chunk_uninit(n) {
                chunk.fill_from_iter(samples.iter().copied());
            }
            AudioCallbackResult::Continue
        }))
        .error_callback(Box::new(move |_, _| lost_flag.store(true, Ordering::Relaxed)))
        .open_stream()
        .map_err(|e| format!("can't open the microphone: {e}"))?;
    if stream.format() != AudioFormat::PCM_Float || stream.channel_count() != 1 {
        return Err(format!("got {:?} with {} channels", stream.format(), stream.channel_count()));
    }
    stream.request_start().map_err(|e| format!("can't start the microphone: {e}"))?;
    let sample_rate = stream.sample_rate() as u32;
    let details = format!(
        "Android input, {sample_rate} Hz, preset {:?}, {:?}",
        stream.input_preset(),
        stream.performance_mode()
    );
    Ok(Opened { stream: Stream { _stream: stream, lost }, name: "headset microphone".into(), sample_rate, details })
}
