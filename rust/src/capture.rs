//! Desktop audio capture (cpal).

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, SampleFormat, SizedSample};
use rtrb::Producer;

pub type Stream = cpal::Stream; // dropping it stops the callback

pub struct Opened {
    pub stream: Stream,
    pub name: String,
    pub sample_rate: u32,
    pub details: String,
}

pub fn lost(_: &Stream) -> bool {
    false
}

fn name_of(d: &cpal::Device) -> String {
    d.description().map(|d| d.name().to_string()).unwrap_or_default()
}

pub fn devices() -> Vec<String> {
    cpal::default_host()
        .input_devices()
        .map(|all| all.map(|d| name_of(&d)).filter(|n| !n.is_empty()).collect())
        .unwrap_or_default()
}

/// `wanted` = device name, "" for the system default.
pub fn open(wanted: &str, prod: Producer<f32>) -> Result<Opened, String> {
    let host = cpal::default_host();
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
    let details = format!(
        "'{name}', {} Hz, {} ch, {:?}",
        config.sample_rate,
        config.channels,
        supported.sample_format()
    );
    Ok(Opened { stream, name, sample_rate: config.sample_rate, details })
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
