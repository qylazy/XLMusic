//! On-device feature extraction for desktop hosts. The layout, segment
//! offsets, STFT bands and tempo gates mirror LocalAudioAnalysis.swift.
//! Only local files are accepted. Playback devices and URLs are never opened.
use rustfft::{Fft, FftPlanner, num_complex::Complex32};
use std::{fs::File, path::Path, sync::Arc};
use symphonia::core::{
    audio::SampleBuffer,
    errors::Error,
    formats::{SeekMode, SeekTo},
    io::MediaSourceStream,
    probe::Hint,
    units::Time,
};

pub fn analyze(path: &Path) -> Option<Vec<f64>> {
    if !path.is_absolute() || !path.symlink_metadata().ok()?.is_file() {
        return None;
    }
    let stream = MediaSourceStream::new(Box::new(File::open(path).ok()?), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|s| s.to_str()) {
        hint.with_extension(ext);
    }
    let mut format = symphonia::default::get_probe()
        .format(&hint, stream, &Default::default(), &Default::default())
        .ok()?
        .format;
    let track = format.default_track()?;
    let id = track.id;
    let params = &track.codec_params;
    let mut decoder = symphonia::default::get_codecs()
        .make(params, &Default::default())
        .ok()?;
    let rate = params.sample_rate? as usize;
    if !(8000..=192000).contains(&rate) {
        return None;
    }
    let time_base = params.time_base;
    let length = params.n_frames.and_then(|frames| {
        let time = time_base?.calc_time(frames);
        let seconds = time.seconds as f64 + time.frac;
        (seconds > 0. && seconds <= 24. * 3600.).then_some((seconds * rate as f64).round() as usize)
    });
    let count = length.unwrap_or(rate * 10).min(rate * 10);
    if count < rate {
        return None;
    }
    let mut starts = match length {
        Some(len) if len > count => [0.15, 0.5, 0.85]
            .map(|pos| {
                ((len as f64 * pos) as usize)
                    .saturating_sub(count / 2)
                    .min(len - count)
            })
            .to_vec(),
        _ => vec![0],
    };
    starts.dedup();
    let mut features = Features::new(rate);
    let mut scratch: Option<SampleBuffer<f32>> = None;
    let mut first = true;
    for start in starts {
        let mut skip = 0;
        if start > 0 {
            match format.seek(
                SeekMode::Accurate,
                SeekTo::Time {
                    time: Time::from(start as f64 / rate as f64),
                    track_id: Some(id),
                },
            ) {
                Ok(seek) => {
                    decoder.reset();
                    if let Some(base) = time_base {
                        let delta = base.calc_time(seek.required_ts.saturating_sub(seek.actual_ts));
                        skip = ((delta.seconds as f64 + delta.frac) * rate as f64).round() as usize;
                        if skip > rate * 15 {
                            continue;
                        }
                    }
                }
                // Some streaming containers do not have a seek table.
                Err(_) if first => (),
                Err(_) => break,
            }
        }
        first = false;
        let mut channels = Vec::<Vec<f32>>::new();
        // Guard corrupt inputs with empty or unrelated packets.
        for _ in 0..32768 {
            let Ok(packet) = format.next_packet() else {
                break;
            };
            if packet.track_id() != id {
                continue;
            }
            let decoded = match decoder.decode(&packet) {
                Ok(buffer) => buffer,
                Err(Error::DecodeError(_)) => continue,
                Err(_) => break,
            };
            let spec = *decoded.spec();
            let width = spec.channels.count();
            if !(1..=8).contains(&width)
                || spec.rate as usize != rate
                || decoded.capacity() > rate * 4
            {
                return None;
            }
            if channels.is_empty() {
                channels = (0..width).map(|_| Vec::with_capacity(count)).collect();
            }
            if channels.len() != width {
                return None;
            }
            if skip >= decoded.frames() {
                skip -= decoded.frames();
                continue;
            }
            if scratch
                .as_ref()
                .is_none_or(|buf| buf.capacity() < decoded.frames() * width)
            {
                scratch = Some(SampleBuffer::new(decoded.capacity() as u64, spec));
            }
            let buffer = scratch.as_mut()?;
            buffer.copy_interleaved_ref(decoded);
            let remaining = count - channels[0].len();
            for frame in buffer
                .samples()
                .chunks_exact(width)
                .skip(skip)
                .take(remaining)
            {
                for (out, sample) in channels.iter_mut().zip(frame) {
                    out.push(*sample);
                }
            }
            skip = 0;
            if channels[0].len() >= count {
                break;
            }
        }
        // Use a single louder channel rather than downmixing out-of-phase stereo.
        let mut loudest = None;
        let mut peak = -1.;
        for channel in &channels {
            let energy: f64 = channel.iter().map(|v| f64::from(*v).powi(2)).sum();
            if energy > peak {
                peak = energy;
                loudest = Some(channel);
            }
        }
        if let Some(pcm) = loudest {
            features.add(pcm)?;
        }
    }
    features.finish()
}

struct Features {
    rate: usize,
    hop: usize,
    fft: Arc<dyn Fft<f32>>,
    window: Vec<f32>,
    ends: [usize; 10],
    spectrum: [f64; 10],
    levels: Vec<f64>,
    correlations: [f64; 96],
    segments: usize,
}

impl Features {
    fn new(rate: usize) -> Self {
        let n = if rate > 64000 { 4096 } else { 2048 };
        let ends = [80, 160, 320, 640, 1250, 2500, 5000, 8000, 12000, rate]
            .map(|f| (f * n / rate + 1).min(n / 2));
        let window = (0..n)
            .map(|i| {
                let phi = std::f64::consts::TAU * i as f64 / n as f64;
                ((2f64 / 3.).sqrt() * (1. - phi.cos())) as f32
            })
            .collect();
        Self {
            rate,
            hop: rate / 100,
            fft: FftPlanner::new().plan_fft_forward(n),
            window,
            ends,
            spectrum: [0.; 10],
            levels: Vec::with_capacity(3000),
            correlations: [0.; 96],
            segments: 0,
        }
    }

    fn add(&mut self, pcm: &[f32]) -> Option<()> {
        let n = self.fft.len();
        let mut input = vec![Complex32::default(); n];
        let mut scratch = vec![Complex32::default(); self.fft.get_inplace_scratch_len()];
        let mut previous = [0.; 10];
        let mut magnitude = 0.;
        let mut envelope = Vec::<f64>::with_capacity(pcm.len() / self.hop);
        for frame in pcm.windows(n).step_by(self.hop) {
            for ((out, sample), weight) in input.iter_mut().zip(frame).zip(&self.window) {
                *out = Complex32::new(sample * weight, 0.);
            }
            self.fft.process_with_scratch(&mut input, &mut scratch);
            let mut lower = 1;
            let power = self.ends.map(|upper| {
                let sum: f64 = input[lower..upper]
                    .iter()
                    .map(|z| f64::from(z.norm_sqr()))
                    .sum();
                lower = upper;
                sum
            });
            let total: f64 = power.iter().sum();
            if !total.is_finite() {
                return None;
            }
            let active = total > (n * n) as f64 * 1e-10;
            if active {
                self.levels.push(10. * total.log10());
            }
            let mut onset = 0.;
            for (i, p) in power.into_iter().enumerate() {
                if active {
                    self.spectrum[i] += p / total;
                }
                let m = p.sqrt();
                magnitude += m;
                onset += (m - previous[i]).max(0.);
                previous[i] = m;
            }
            envelope.push(if envelope.is_empty() { 0. } else { onset });
        }
        if envelope.len() < 300 || magnitude <= 0. {
            return Some(());
        }
        self.segments += 1;
        let floor = 0.035 * magnitude / envelope.len() as f64;
        if envelope
            .windows(3)
            .filter(|w| w[1] > floor && w[1] > w[0] && w[1] >= w[2])
            .take(4)
            .count()
            < 4
        {
            return Some(());
        }
        let mean = envelope.iter().sum::<f64>() / envelope.len() as f64;
        for value in &mut envelope {
            *value -= mean;
        }
        let energy: f64 = envelope.iter().map(|v| v * v).sum();
        if energy > 0. {
            for lag in 31..=95 {
                self.correlations[lag] += envelope
                    .iter()
                    .zip(&envelope[lag..])
                    .map(|(a, b)| a * b)
                    .sum::<f64>()
                    / energy;
            }
        }
        Some(())
    }

    fn finish(mut self) -> Option<Vec<f64>> {
        let len = self.levels.len();
        if len < 50 {
            return None;
        }
        self.levels.sort_unstable_by(f64::total_cmp);
        let range = self.levels[len * 9 / 10] - self.levels[len / 10];
        let c = self.correlations;
        let best = (33..=94).fold(32, |best, i| if c[i] > c[best] { i } else { best });
        let mut lag = best as f64;
        let curvature = 2. * c[best] - c[best - 1] - c[best + 1];
        if curvature > 1e-9 {
            lag += (0.5 * (c[best + 1] - c[best - 1]) / curvature).clamp(-0.5, 0.5);
        }
        let confidence = (c[best] / self.segments.max(1) as f64).clamp(0., 1.);
        let bpm = if confidence > 0. {
            60. * self.rate as f64 / (self.hop as f64 * lag)
        } else {
            0.
        };
        let mut vector = self.spectrum.map(|v| v / len as f64).to_vec();
        vector.extend([(range / 24.).min(1.), bpm, confidence]);
        Some(vector)
    }
}
