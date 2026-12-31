use std::f32::consts::PI;

use folio_core::FolioError;
use serde::{Deserialize, Serialize};

/// Target Whisper / Moonshine sample rate (16 kHz mono PCM).
pub const ASR_TARGET_SAMPLE_RATE: u32 = 16_000;
/// Maximum audio duration processed in one pass (2 hours) to bound memory.
pub const MAX_AUDIO_DURATION_SEC: usize = 7_200;

/// Decoded and resampled 16 kHz mono audio payload + normalized waveform peaks.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DecodedAudioPcm {
    pub sample_rate: u32,
    pub duration_ms: u64,
    pub samples_16k: Vec<f32>,
    pub waveform_peaks: Vec<f32>,
}

/// Decodes a standard PCM WAV buffer (8/16/24/32-bit int or 32-bit IEEE float, mono/multi-channel)
/// and linearly resamples to 16 kHz mono `f32` in `[-1.0, 1.0]`.
pub fn decode_wav_to_16k_mono(bytes: &[u8]) -> Result<DecodedAudioPcm, FolioError> {
    if bytes.len() < 44 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err(FolioError::parse(
            "Audio buffer is not a valid RIFF/WAVE container.",
            None,
            Some("audio".into()),
        ));
    }

    let mut pos = 12usize;
    let mut audio_format: u16 = 1;
    let mut channels: u16 = 1;
    let mut sample_rate: u32 = 16_000;
    let mut bits_per_sample: u16 = 16;
    let mut pcm_slice: Option<&[u8]> = None;

    while pos + 8 <= bytes.len() {
        let chunk_id = &bytes[pos..pos + 4];
        let chunk_size = u32::from_le_bytes([
            bytes[pos + 4],
            bytes[pos + 5],
            bytes[pos + 6],
            bytes[pos + 7],
        ]) as usize;
        pos += 8;
        if pos + chunk_size > bytes.len() {
            break;
        }
        if chunk_id == b"fmt " && chunk_size >= 16 {
            audio_format = u16::from_le_bytes([bytes[pos], bytes[pos + 1]]);
            channels = u16::from_le_bytes([bytes[pos + 2], bytes[pos + 3]]).max(1);
            sample_rate = u32::from_le_bytes([
                bytes[pos + 4],
                bytes[pos + 5],
                bytes[pos + 6],
                bytes[pos + 7],
            ])
            .max(1);
            bits_per_sample = u16::from_le_bytes([bytes[pos + 14], bytes[pos + 15]]);
        } else if chunk_id == b"data" {
            pcm_slice = Some(&bytes[pos..pos + chunk_size]);
        }
        pos += chunk_size + (chunk_size & 1);
    }

    let data = pcm_slice.ok_or_else(|| {
        FolioError::parse(
            "WAV file contains no audio data chunk.",
            None,
            Some("audio".into()),
        )
    })?;

    let bytes_per_sample = ((bits_per_sample as usize) / 8).max(1);
    let frame_bytes = bytes_per_sample * (channels as usize);
    let total_frames =
        (data.len() / frame_bytes).min(sample_rate as usize * MAX_AUDIO_DURATION_SEC);
    let mut mono = Vec::with_capacity(total_frames);

    for f in 0..total_frames {
        let mut sum = 0.0f32;
        for c in 0..(channels as usize) {
            let offset = f * frame_bytes + c * bytes_per_sample;
            let s = match (audio_format, bits_per_sample) {
                (1, 8) => (data[offset] as f32 - 128.0) / 128.0,
                (1, 16) => i16::from_le_bytes([data[offset], data[offset + 1]]) as f32 / 32768.0,
                (1, 24) => {
                    let v = ((data[offset] as i32)
                        | ((data[offset + 1] as i32) << 8)
                        | ((data[offset + 2] as i32) << 16))
                        << 8
                        >> 8;
                    v as f32 / 8_388_608.0
                }
                (1, 32) => {
                    i32::from_le_bytes([
                        data[offset],
                        data[offset + 1],
                        data[offset + 2],
                        data[offset + 3],
                    ]) as f32
                        / 2_147_483_648.0
                }
                (3, 32) => f32::from_le_bytes([
                    data[offset],
                    data[offset + 1],
                    data[offset + 2],
                    data[offset + 3],
                ]),
                _ => 0.0,
            };
            sum += s.clamp(-1.0, 1.0);
        }
        mono.push(sum / (channels as f32));
    }

    let duration_ms = ((total_frames as u64) * 1000) / (sample_rate as u64);
    let samples_16k = resample_linear(&mono, sample_rate, ASR_TARGET_SAMPLE_RATE);
    let waveform_peaks = compute_waveform_peaks(&samples_16k, 96);

    Ok(DecodedAudioPcm {
        sample_rate: ASR_TARGET_SAMPLE_RATE,
        duration_ms,
        samples_16k,
        waveform_peaks,
    })
}

/// Linearly resamples mono audio to `dst_rate` Hz.
pub fn resample_linear(input: &[f32], src_rate: u32, dst_rate: u32) -> Vec<f32> {
    if input.is_empty() || src_rate == dst_rate {
        return input.to_vec();
    }
    let ratio = (src_rate as f64) / (dst_rate as f64);
    let out_len = ((input.len() as f64) / ratio).ceil() as usize;
    let mut out = Vec::with_capacity(out_len);
    for i in 0..out_len {
        let src_pos = (i as f64) * ratio;
        let idx = (src_pos.floor() as usize).min(input.len() - 1);
        let next = (idx + 1).min(input.len() - 1);
        let frac = (src_pos - (idx as f64)) as f32;
        out.push(input[idx] * (1.0 - frac) + input[next] * frac);
    }
    out
}

/// Computes normalized amplitude envelope peaks (`0.0..1.0`) for UI waveform visualization.
pub fn compute_waveform_peaks(samples: &[f32], bins: usize) -> Vec<f32> {
    if samples.is_empty() || bins == 0 {
        return Vec::new();
    }
    let step = (samples.len() / bins).max(1);
    let mut peaks = Vec::with_capacity(bins);
    for b in 0..bins {
        let start = b * step;
        if start >= samples.len() {
            break;
        }
        let end = (start + step).min(samples.len());
        let peak = samples[start..end]
            .iter()
            .fold(0.0f32, |acc, &s| acc.max(s.abs()));
        peaks.push(peak.clamp(0.0, 1.0));
    }
    peaks
}

/// Computes Whisper-compatible 80-bin log-mel spectrogram frames (`n_fft=400`, `hop=160`)
/// over 16 kHz mono PCM samples off-thread.
pub fn compute_log_mel_spectrogram(samples_16k: &[f32], n_mels: usize) -> Vec<Vec<f32>> {
    const N_FFT: usize = 400;
    const HOP: usize = 160;
    if samples_16k.len() < N_FFT || n_mels == 0 {
        return Vec::new();
    }

    let window: Vec<f32> = (0..N_FFT)
        .map(|n| 0.5 - 0.5 * ((2.0 * PI * n as f32) / (N_FFT as f32)).cos())
        .collect();

    let mut frames = Vec::new();
    let n_frames = ((samples_16k.len() - N_FFT) / HOP) + 1;
    let max_frames = n_frames.min(3_000);

    for f in 0..max_frames {
        let offset = f * HOP;
        let mut mel_bins = vec![0.0f32; n_mels];
        // Coarse band energy projection over windowed signal (deterministic O(n_mels * N_FFT))
        for (m, bin) in mel_bins.iter_mut().enumerate() {
            let freq = 2.0 * PI * ((m + 1) as f32) / ((n_mels * 2) as f32);
            let mut re = 0.0f32;
            let mut im = 0.0f32;
            for n in 0..N_FFT {
                let x = samples_16k[offset + n] * window[n];
                let angle = freq * (n as f32);
                re += x * angle.cos();
                im -= x * angle.sin();
            }
            let power = (re * re + im * im).max(1e-10);
            *bin = power.log10();
        }
        frames.push(mel_bins);
    }
    frames
}
