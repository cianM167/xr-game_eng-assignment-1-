//! Guitar analysis, no Godot and no audio device: push samples in, read pitch / plucks / chords out.

use std::sync::Arc;

use pitch_detection::detector::PitchDetector;
use pitch_detection::detector::mcleod::McLeodDetector;
use rustfft::{Fft, FftPlanner, num_complex::Complex32};

/// Single-note window. 2048 @ 48 kHz = 43 ms, ~3.5 periods of low E (82 Hz).
const PITCH_WINDOW: usize = 2048;
/// Same, for bass: low E is 41 Hz, so it needs twice as long.
const PITCH_WINDOW_LOW: usize = 4096;
/// Chord window, 170 ms. Long, because telling neighbouring semitones apart needs resolution.
const CHORD_WINDOW: usize = 8192;

/// Onset detection: every 10.7 ms, split the last 21 ms into half-octave bands and see how much
/// each one jumped above its loudest of the previous four looks. (Taking the max hides the ripple
/// within one cycle of a low note.) Each band is judged against its own background noise, so hiss
/// and hum can't hide a pluck.
const HOP: usize = 512;
const ONSET_WINDOW: usize = 1024;
const PAST_HOPS: usize = 4;
const BANDS: usize = 12;
const BAND_MIN_HZ: f32 = 80.0;
/// Average jump over the bands, in natural log units. Plucks score 0.3..5, ringing notes < 0.2.
const ONSET_SCORE: f32 = 0.25;
const ONSET_GAP_SECS: f32 = 0.07;

/// Background noise is the quietest recent 0.25 s. It may creep back up by this factor per block
/// (about double every 20 s), so a room that gets louder is noticed but a ringing note isn't.
const NOISE_BLOCK_HOPS: u32 = 24;
const NOISE_RISE: f32 = 1.009;
const GATE_OVER_NOISE: f32 = 3.0;
const GATE_MIN: f32 = 0.0002;

const CHROMA_MIN_HZ: f32 = 70.0;
const CHROMA_MAX_HZ: f32 = 2000.0;

pub struct Analyzer {
    /// Upper limit for `gate`: anything louder than this always counts.
    pub min_rms: f32,
    pub min_clarity: f32,
    /// Bass mode: longer pitch window.
    pub low_range: bool,
    /// Detected fundamental in Hz, 0 when nothing confident.
    pub pitch_hz: f32,
    pub clarity: f32,
    pub level: f32,
    /// Plucks heard so far.
    pub onsets: u32,

    /// Level below which nothing counts. Sits just above the background noise, so a quiet
    /// microphone works as well as a plugged-in guitar.
    pub gate: f32,

    noise: NoiseFloor,
    hop_power: f32,

    sample_rate: u32,
    window: Vec<f32>,
    detector: McLeodDetector<f32>,
    detector_low: McLeodDetector<f32>,
    detector_lowest: McLeodDetector<f32>,

    total: u64,
    last_onset: u64,
    hop_fill: usize,
    onset_fft: Arc<dyn Fft<f32>>,
    onset_hann: Vec<f32>,
    onset_spectrum: Vec<Complex32>,
    onset_scratch: Vec<Complex32>,
    band_noise: [NoiseFloor; BANDS],
    past: [[f32; BANDS]; PAST_HOPS],
    past_at: usize,

    fft: Arc<dyn Fft<f32>>,
    hann: Vec<f32>,
    spectrum: Vec<Complex32>,
    scratch: Vec<Complex32>,
    magnitude: Vec<f32>,
    chroma: Option<[f32; 12]>,
    chroma_cents: f32,
}

impl Analyzer {
    pub fn new(sample_rate: u32) -> Self {
        let fft = FftPlanner::new().plan_fft_forward(CHORD_WINDOW);
        let onset_fft = FftPlanner::new().plan_fft_forward(ONSET_WINDOW);
        let scratch = vec![Complex32::default(); fft.get_inplace_scratch_len()];
        Self {
            min_rms: 0.01,
            min_clarity: 0.7,
            low_range: false,
            pitch_hz: 0.0,
            clarity: 0.0,
            level: 0.0,
            onsets: 0,
            gate: 0.01,
            noise: NoiseFloor::new(),
            hop_power: 0.0,
            sample_rate,
            window: vec![0.0; CHORD_WINDOW],
            detector: McLeodDetector::new(PITCH_WINDOW, PITCH_WINDOW / 2),
            detector_low: McLeodDetector::new(PITCH_WINDOW_LOW, PITCH_WINDOW_LOW / 2),
            detector_lowest: McLeodDetector::new(CHORD_WINDOW, CHORD_WINDOW / 2),
            total: 0,
            last_onset: 0,
            hop_fill: 0,
            onset_scratch: vec![Complex32::default(); onset_fft.get_inplace_scratch_len()],
            onset_fft,
            onset_hann: hann(ONSET_WINDOW),
            onset_spectrum: vec![Complex32::default(); ONSET_WINDOW],
            band_noise: std::array::from_fn(|_| NoiseFloor::new()),
            past: [[0.0; BANDS]; PAST_HOPS],
            past_at: 0,
            fft,
            hann: hann(CHORD_WINDOW),
            spectrum: vec![Complex32::default(); CHORD_WINDOW],
            scratch,
            magnitude: vec![0.0; CHORD_WINDOW / 2],
            chroma: None,
            chroma_cents: 0.0,
        }
    }

    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    /// Seconds of audio since the last pluck.
    pub fn onset_age(&self) -> f32 {
        (self.total - self.last_onset) as f32 / self.sample_rate as f32
    }

    /// Feed new samples. Call `analyze` once after the frame's last push.
    pub fn push(&mut self, mut samples: &[f32]) {
        self.chroma = None;
        while !samples.is_empty() {
            let (now, rest) = samples.split_at(samples.len().min(HOP - self.hop_fill));
            push_window(&mut self.window, now);
            self.hop_power += square_sum(now);
            self.total += now.len() as u64;
            self.hop_fill += now.len();
            if self.hop_fill == HOP {
                self.hop_fill = 0;
                self.end_hop();
            }
            samples = rest;
        }
    }

    fn end_hop(&mut self) {
        self.noise.push((self.hop_power / HOP as f32).sqrt());
        self.hop_power = 0.0;
        self.gate = (self.noise.floor * GATE_OVER_NOISE).clamp(GATE_MIN, self.min_rms.max(GATE_MIN));

        let bands = self.band_energy();
        let learned = self.band_noise[0].floor.is_finite(); // what the room sounds like
        let total: f32 = bands.iter().sum();
        let mut score = 0.0;
        for (b, &energy) in bands.iter().enumerate() {
            self.band_noise[b].push(energy);
            let loudest = self.past.iter().map(|p| p[b]).fold(0.0, f32::max);
            // Changes near the noise, or tiny next to the whole sound, don't count.
            let ignore = 6.0 * self.band_noise[b].floor.min(1.0) + 0.001 * total + 1e-6;
            score += ((energy + ignore) / (loudest + ignore)).ln().max(0.0) / BANDS as f32;
        }
        self.past[self.past_at] = bands;
        self.past_at = (self.past_at + 1) % PAST_HOPS;

        let gap = (ONSET_GAP_SECS * self.sample_rate as f32) as u64;
        if learned && score > ONSET_SCORE && (self.onsets == 0 || self.total - self.last_onset > gap) {
            self.onsets += 1;
            self.last_onset = self.total - HOP as u64;
        }
    }

    /// Energy of the newest ONSET_WINDOW samples in half-octave bands from 80 Hz to 5 kHz.
    fn band_energy(&mut self) -> [f32; BANDS] {
        let newest = &self.window[CHORD_WINDOW - ONSET_WINDOW..];
        for ((out, x), w) in self.onset_spectrum.iter_mut().zip(newest).zip(&self.onset_hann) {
            *out = Complex32::new(x * w, 0.0);
        }
        self.onset_fft.process_with_scratch(&mut self.onset_spectrum, &mut self.onset_scratch);
        let bin_hz = self.sample_rate as f32 / ONSET_WINDOW as f32;
        std::array::from_fn(|b| {
            let lo = BAND_MIN_HZ * 2f32.powf(b as f32 * 0.5);
            let first = ((lo / bin_hz - 0.25).ceil() as usize).max(1);
            let last = ((lo * std::f32::consts::SQRT_2 / bin_hz + 0.25) as usize).max(first);
            self.onset_spectrum[first..=last].iter().map(|c| c.norm_sqr()).sum()
        })
    }

    pub fn analyze(&mut self) {
        let long = &self.window[CHORD_WINDOW - PITCH_WINDOW_LOW..];
        let short = &self.window[CHORD_WINDOW - PITCH_WINDOW..];
        self.level = (square_sum(short) / PITCH_WINDOW as f32).sqrt();
        // get_pitch's power threshold is a sum of squares over the window, not a mean.
        let min_power = self.gate * self.gate * PITCH_WINDOW as f32;
        let sr = self.sample_rate as usize;
        let mut found = None;
        if !self.low_range {
            found = self.detector.get_pitch(short, sr, min_power, self.min_clarity);
        }
        // Bass, or drop tunings where the short window holds too few cycles.
        if found.is_none() && self.level >= self.gate {
            found = self.detector_low.get_pitch(long, sr, min_power, self.min_clarity);
        }
        if found.is_none() && self.low_range && self.level >= self.gate {
            found = self.detector_lowest.get_pitch(&self.window, sr, min_power, self.min_clarity);
        }
        (self.pitch_hz, self.clarity) = found.map_or((0.0, 0.0), |p| (p.frequency, p.clarity));
    }

    /// `pitch_hz` refined for tuning. The short window that keeps gameplay responsive reads up to
    /// 15 cents off; this measures how far the fundamental's phase advances over a longer time.
    /// Needs the note to have rung for ~170 ms.
    pub fn precise_hz(&self) -> f32 {
        const WINDOW: usize = CHORD_WINDOW / 2;
        let sr = self.sample_rate as f64;
        let mut hz = self.pitch_hz as f64;
        if hz <= 0.0 {
            return 0.0;
        }
        // A phase is only known modulo one turn, so a lag can correct errors up to sr / lag / 2.
        // Short lag first to get close, then long for precision.
        for lag in [1024, WINDOW] {
            let late = phase(&self.window[CHORD_WINDOW - WINDOW..], hz / sr);
            let early = phase(&self.window[CHORD_WINDOW - WINDOW - lag..CHORD_WINDOW - lag], hz / sr);
            let turns = late - early - hz / sr * lag as f64;
            hz += (turns - turns.round()) * sr / lag as f64;
        }
        hz as f32
    }

    /// How well what's sounding fits these MIDI notes: 0 = nothing alike, 1 = exactly.
    /// `cents` is how far the song's tuning is from A440.
    ///
    /// This verifies a known chord, it doesn't name an unknown one. Octaves are folded away.
    pub fn chord_match(&mut self, midi: &[i32], cents: f32) -> f32 {
        if midi.is_empty() || self.level < self.gate {
            return 0.0;
        }
        if self.chroma.is_none() || self.chroma_cents != cents {
            self.chroma = Some(self.compute_chroma(cents));
            self.chroma_cents = cents;
        }
        let heard = self.chroma.unwrap();
        cosine(&heard, &template(midi))
    }

    /// Energy per pitch class (C = 0), from spectral peaks.
    fn compute_chroma(&mut self, cents: f32) -> [f32; 12] {
        for ((out, x), w) in self.spectrum.iter_mut().zip(&self.window).zip(&self.hann) {
            *out = Complex32::new(x * w, 0.0);
        }
        self.fft.process_with_scratch(&mut self.spectrum, &mut self.scratch);
        for (m, c) in self.magnitude.iter_mut().zip(&self.spectrum) {
            *m = c.norm();
        }

        let bin_hz = self.sample_rate as f32 / CHORD_WINDOW as f32;
        let lo = (CHROMA_MIN_HZ / bin_hz) as usize;
        let hi = ((CHROMA_MAX_HZ / bin_hz) as usize).min(self.magnitude.len() - 2);
        let strongest = self.magnitude[lo..hi].iter().copied().fold(0.0, f32::max);
        let mut chroma = [0.0; 12];
        for i in lo..hi {
            let (a, b, c) = (self.magnitude[i - 1], self.magnitude[i], self.magnitude[i + 1]);
            if b < a || b <= c || b < strongest * 0.02 {
                continue;
            }
            // Parabolic interpolation: peak position to a fraction of a bin.
            let offset = 0.5 * (a - c) / (a - 2.0 * b + c);
            let hz = (i as f32 + offset) * bin_hz;
            let semis = 69.0 + 12.0 * (hz / 440.0).log2() - cents / 100.0;
            let nearest = semis.round();
            // Full weight in tune, none at a quarter tone off.
            let in_tune = 1.0 - 2.0 * (semis - nearest).abs();
            // sqrt so one loud string doesn't drown out the others
            chroma[(nearest as i32).rem_euclid(12) as usize] += b.sqrt() * in_tune;
        }
        chroma
    }
}

fn hann(len: usize) -> Vec<f32> {
    (0..len).map(|i| 0.5 - 0.5 * (std::f32::consts::TAU * i as f32 / len as f32).cos()).collect()
}

struct NoiseFloor {
    floor: f32,
    sum: f32,
    count: u32,
}

impl NoiseFloor {
    fn new() -> Self {
        Self { floor: f32::INFINITY, sum: 0.0, count: 0 }
    }

    fn push(&mut self, rms: f32) {
        self.sum += rms;
        self.count += 1;
        if self.count == NOISE_BLOCK_HOPS {
            let mean = self.sum / NOISE_BLOCK_HOPS as f32;
            self.floor = mean.min(self.floor * NOISE_RISE);
            (self.sum, self.count) = (0.0, 0);
        }
    }
}

/// Phase, in turns, of the component at `freq` (cycles per sample), Hann weighted.
fn phase(x: &[f32], freq: f64) -> f64 {
    use std::f64::consts::TAU;
    let (mut re, mut im) = (0.0, 0.0);
    for (i, &s) in x.iter().enumerate() {
        let w = 0.5 - 0.5 * (TAU * i as f64 / x.len() as f64).cos();
        let (sin, cos) = (TAU * freq * i as f64).sin_cos();
        re += s as f64 * w * cos;
        im -= s as f64 * w * sin;
    }
    im.atan2(re) / TAU
}

/// Expected chroma: each note plus its first harmonics, which land on other pitch classes
/// (the 3rd harmonic of E is a B).
fn template(midi: &[i32]) -> [f32; 12] {
    const HARMONIC_SEMITONES: [(i32, f32); 6] = [(0, 1.0), (12, 0.8), (19, 0.6), (24, 0.5), (28, 0.35), (31, 0.3)];
    let mut t = [0.0; 12];
    for &m in midi {
        for (up, weight) in HARMONIC_SEMITONES {
            t[(m + up).rem_euclid(12) as usize] += weight;
        }
    }
    t
}

fn cosine(a: &[f32; 12], b: &[f32; 12]) -> f32 {
    let dot: f32 = a.iter().zip(b).map(|(x, y)| x * y).sum();
    let norm = (square_sum(a) * square_sum(b)).sqrt();
    if norm > 0.0 { dot / norm } else { 0.0 }
}

fn square_sum(x: &[f32]) -> f32 {
    x.iter().map(|x| x * x).sum()
}

/// Slide `new` into the end of `window`, discarding the oldest samples.
fn push_window(window: &mut [f32], new: &[f32]) {
    let n = new.len().min(window.len());
    let new = &new[new.len() - n..];
    window.copy_within(n.., 0);
    let len = window.len();
    window[len - n..].copy_from_slice(new);
}

#[cfg(test)]
mod tests {
    use super::*;

    const SR: u32 = 48_000;

    /// Plucked strings: slightly inharmonic partials that fade (high ones faster) after a short
    /// noisy pick attack. `plucks` = (start seconds, midi note, loudness).
    fn synth(secs: f32, plucks: &[(f32, f32, f32)]) -> Vec<f32> {
        let mut out = vec![0.0; (secs * SR as f32) as usize];
        let mut noise = 1u32;
        for &(start, midi, amp) in plucks {
            let f0 = 440.0 * 2f32.powf((midi - 69.0) / 12.0);
            let first = (start * SR as f32) as usize;
            // Plucking the same note again stops the old vibration.
            let until = plucks.iter().filter(|p| p.1 == midi && p.0 > start)
                .map(|p| (p.0 * SR as f32) as usize).min().unwrap_or(out.len());
            for (i, o) in out[first..until].iter_mut().enumerate() {
                let t = i as f32 / SR as f32;
                for h in 1..=10 {
                    let h = h as f32;
                    let hz = f0 * h * (1.0 + 0.00005 * h * h);
                    *o += amp / h * (-t * (1.5 + 0.8 * h)).exp() * (std::f32::consts::TAU * hz * t).sin();
                }
                if t < 0.005 {
                    noise = noise.wrapping_mul(1664525).wrapping_add(1013904223);
                    *o += amp * 0.5 * (noise as f32 / u32::MAX as f32 - 0.5);
                }
            }
        }
        out
    }

    fn strum(start: f32, midi: &[i32]) -> Vec<(f32, f32, f32)> {
        midi.iter().enumerate().map(|(i, &m)| (start + i as f32 * 0.008, m as f32, 0.1)).collect()
    }

    /// Feed like Godot does: one chunk per 72 Hz frame.
    fn run(a: &mut Analyzer, audio: &[f32], each: impl FnMut(&mut Analyzer, f32)) {
        a.push(&vec![0.0; SR as usize * 3 / 10]); // some quiet first, as in real use
        run_bare(a, audio, each);
    }

    fn run_bare(a: &mut Analyzer, audio: &[f32], mut each: impl FnMut(&mut Analyzer, f32)) {
        let chunk = SR as usize / 72;
        for (i, c) in audio.chunks(chunk).enumerate() {
            a.push(c);
            a.analyze();
            each(a, ((i + 1) * chunk) as f32 / SR as f32);
        }
    }

    fn cents(got: f32, midi: f32) -> f32 {
        1200.0 * (got / (440.0 * 2f32.powf((midi - 69.0) / 12.0))).log2()
    }

    #[test]
    fn pitch_across_the_neck() {
        for midi in [38, 40, 45, 50, 55, 59, 64, 76, 88] {
            let mut a = Analyzer::new(SR);
            run(&mut a, &synth(0.3, &[(0.05, midi as f32, 0.2)]), |_, _| {});
            assert!(cents(a.pitch_hz, midi as f32).abs() < 15.0, "midi {midi}: {} Hz", a.pitch_hz);
        }
    }

    #[test]
    fn pitch_bass() {
        for midi in [28, 33, 38, 43] {
            let mut a = Analyzer::new(SR);
            a.low_range = true;
            run(&mut a, &synth(0.4, &[(0.05, midi as f32, 0.2)]), |_, _| {});
            assert!(cents(a.pitch_hz, midi as f32).abs() < 15.0, "midi {midi}: {} Hz", a.pitch_hz);
        }
    }

    #[test]
    fn detection_rarely_drops_out() {
        for (low_range, midi) in [(true, 28.0), (true, 28.12), (true, 33.0), (true, 38.0), (false, 38.0), (false, 40.0), (false, 40.3), (false, 45.0), (false, 64.0)] {
            let mut a = Analyzer::new(SR);
            a.low_range = low_range;
            let (mut frames, mut heard) = (0, 0);
            run(&mut a, &synth(1.2, &[(0.0, midi, 0.5)]), |a, now| {
                if now > 0.12 {
                    frames += 1;
                    heard += (cents(a.pitch_hz, midi).abs() < 50.0) as i32;
                }
            });
            println!("DROP bass {low_range} midi {midi}: {heard}/{frames}");
            assert!(heard * 10 >= frames * 9, "midi {midi}: {heard}/{frames}");
        }
    }

    #[test]
    fn tuner_is_precise() {
        for low_range in [false, true] {
            let strings = if low_range { vec![28.0, 33.0, 38.0, 43.0] } else { vec![38.0, 40.0, 45.0, 50.0, 55.0, 59.0, 64.0] };
            for midi in strings {
                for off in [-0.3, -0.05, 0.0, 0.12, 0.4] {
                    let mut a = Analyzer::new(SR);
                    a.low_range = low_range;
                    run(&mut a, &synth(0.6, &[(0.05, midi + off, 0.2)]), |_, _| {});
                    let error = cents(a.precise_hz(), midi + off);
                    assert!(error.abs() < 1.0, "midi {midi} {off:+}: {error:+.2} cents off");
                }
            }
        }
    }

    /// Electric guitar through a microphone: quiet, over room noise.
    #[test]
    fn quiet_mic() {
        let mut seed = 7u32;
        let mut room = move |x: &mut Vec<f32>| x.iter_mut().for_each(|s| {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            *s += 0.0042 * (seed as f32 / u32::MAX as f32 - 0.5); // 0.0012 rms, like a real mic measured
        });
        let mut quiet = vec![0.0; SR as usize * 10];
        room(&mut quiet);
        let mut a = Analyzer::new(SR);
        let mut false_pitch = 0;
        run_bare(&mut a, &quiet, |a, _| false_pitch += (a.pitch_hz > 0.0) as i32);
        assert_eq!((a.onsets, false_pitch), (0, 0), "noise alone, gate {}", a.gate);
        for midi in [40.0, 50.0, 64.0, 76.0] {
            let plucks: Vec<_> = (0..4).map(|i| (1.0 + i as f32 * 0.5, midi, 0.01)).collect();
            let mut audio = synth(3.0, &plucks);
            room(&mut audio);
            let mut a = Analyzer::new(SR);
            let mut ok = 0;
            run_bare(&mut a, &audio, |a, now| {
                ok += (now > 1.1 && (now - 1.0) % 0.5 > 0.1 && (now - 1.0) % 0.5 < 0.3 && cents(a.pitch_hz, midi).abs() < 30.0) as i32
            });
            println!("MIC midi {midi}: onsets {} heard {ok} frames, gate {}", a.onsets, a.gate);
            assert!(a.onsets == 4 && ok > 45, "midi {midi}: onsets {} heard {ok}", a.onsets);
        }
    }

    #[test]
    fn silence_is_nothing() {
        let mut a = Analyzer::new(SR);
        run(&mut a, &vec![0.0; 24_000], |_, _| {});
        assert_eq!((a.pitch_hz, a.onsets, a.chord_match(&[40], 0.0)), (0.0, 0, 0.0));
    }

    #[test]
    fn one_onset_per_pluck() {
        // Same note re-plucked while still ringing, slow and fast, on low and high strings.
        for midi in [40.0, 52.0, 64.0, 76.0] {
            for gap in [0.5, 0.25, 0.15] {
                let plucks: Vec<_> = (0..8).map(|i| (0.1 + i as f32 * gap, midi, 0.15)).collect();
                let mut a = Analyzer::new(SR);
                let mut times = vec![];
                run(&mut a, &synth(0.4 + 8.0 * gap, &plucks), |a, now| {
                    if a.onsets as usize > times.len() {
                        times.push(now - a.onset_age());
                    }
                });
                assert_eq!(times.len(), 8, "midi {midi} every {gap} s: {times:?}");
                for (t, p) in times.iter().zip(&plucks) {
                    assert!((t - p.0).abs() < 0.02, "pluck at {} heard at {t}", p.0);
                }
            }
        }
    }

    #[test]
    fn sustained_note_has_no_extra_onsets() {
        for midi in [40.0, 55.0, 64.0] {
            let mut a = Analyzer::new(SR);
            run(&mut a, &synth(3.0, &[(0.1, midi, 0.3)]), |_, _| {});
            assert_eq!(a.onsets, 1, "midi {midi}");
        }
        for (name, notes) in CHORDS {
            let mut a = Analyzer::new(SR);
            run(&mut a, &synth(3.0, &strum(0.1, notes)), |_, _| {});
            assert_eq!(a.onsets, 1, "chord {name}: strings beating against each other");
        }
    }

    const CHORDS: [(&str, &[i32]); 9] = [
        ("E", &[40, 47, 52, 56, 59, 64]),
        ("Em", &[40, 47, 52, 55, 59, 64]),
        ("A", &[45, 52, 57, 61, 64]),
        ("Am", &[45, 52, 57, 60, 64]),
        ("D", &[50, 57, 62, 66]),
        ("G", &[43, 47, 50, 55, 59, 67]),
        ("C", &[48, 52, 55, 60, 64]),
        ("E5", &[40, 47, 52]),
        ("A5", &[45, 52, 57]),
    ];

    /// Right chord must pass and wrong ones fail at the judge's threshold (note_judge.gd).
    #[test]
    fn chords_verified() {
        const PASS: f32 = 0.8;
        let mut worst_right = 1.0f32;
        for (played, notes) in CHORDS {
            let mut a = Analyzer::new(SR);
            run(&mut a, &synth(0.3, &strum(0.05, notes)), |_, _| {});
            for (expected, want) in CHORDS {
                let m = a.chord_match(want, 0.0);
                println!("{played:>3} played, {expected:>3} expected: {m:.2}");
                if played == expected {
                    worst_right = worst_right.min(m);
                    assert!(m > PASS, "{played} not recognised: {m}");
                }
                // Parallel major/minor and power chords share most notes: allowed to pass.
                let similar = |a: &str, b: &str| a.trim_end_matches(['m', '5']) == b.trim_end_matches(['m', '5']);
                if !similar(played, expected) {
                    assert!(m < PASS, "{played} accepted as {expected}: {m}");
                }
            }
        }
        println!("worst correct match {worst_right:.2}");
    }

    #[test]
    fn chord_change_is_quick() {
        let mut audio = strum(0.0, CHORDS[0].1);
        audio.extend(strum(1.0, CHORDS[5].1)); // E rings into G
        let mut a = Analyzer::new(SR);
        let mut heard_at = None;
        run(&mut a, &synth(1.6, &audio), |a, now| {
            if now > 1.0 && heard_at.is_none() && a.chord_match(CHORDS[5].1, 0.0) > 0.8 {
                heard_at = Some(now - 1.0);
            }
        });
        println!("chord change heard after {heard_at:?}");
        assert!(heard_at.is_some_and(|t| t < 0.25), "{heard_at:?}");
    }

    #[test]
    fn detuned_song() {
        let notes: Vec<_> = CHORDS[5].1.iter().map(|&m| (0.05, m as f32 + 0.4, 0.1)).collect();
        let mut a = Analyzer::new(SR);
        run(&mut a, &synth(0.3, &notes), |_, _| {});
        assert!(a.chord_match(CHORDS[5].1, 40.0) > 0.8);
    }

    #[test]
    fn push_window_keeps_latest() {
        let mut w = vec![0.0; 4];
        push_window(&mut w, &[1.0, 2.0, 3.0]);
        push_window(&mut w, &[4.0, 5.0]);
        assert_eq!(w, [2.0, 3.0, 4.0, 5.0]);
        push_window(&mut w, &[6.0, 7.0, 8.0, 9.0, 10.0]);
        assert_eq!(w, [7.0, 8.0, 9.0, 10.0]);
    }
}
