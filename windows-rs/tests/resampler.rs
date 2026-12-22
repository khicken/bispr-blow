use bisprblow::wdl_resampler::WdlResampler;

// tests/data/resampled-*.f32 is what NAudio 3.3.0 made of the same input, through the calls in Parakeet.cs.
const BUFFERS: [usize; 7] = [480, 441, 1, 1103, 960, 7, 2400];

fn input(count: usize) -> Vec<f32> {
    let mut state: u32 = 12345;
    (0..count)
        .map(|i| {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            let noise = state as i32 as f32 / 2147483648.0;
            // A triangle wave that climbs in pitch, then silence, so the filter also decays.
            let period = 400 - (i * 390 / count) as i32;
            let saw = (i as i32 % period) as f32 / period as f32;
            if i > count * 9 / 10 { 0.0 } else { noise * 0.25 + saw * 0.5 }
        })
        .collect()
}

fn golden(rate: u32) -> Vec<f32> {
    let bytes = std::fs::read(format!("{}/tests/data/resampled-{rate}.f32", env!("CARGO_MANIFEST_DIR"))).unwrap();
    bytes.chunks_exact(4).map(|b| f32::from_le_bytes(b.try_into().unwrap())).collect()
}

#[test]
fn matches_naudio_at_every_rate() {
    for rate in [8_000, 44_100, 48_000, 96_000] {
        let samples = input(rate as usize / 2);
        let mut resampler = WdlResampler::new(rate, 16_000);
        let (mut out, mut at) = (Vec::new(), 0);
        for size in BUFFERS.iter().cycle() {
            if at == samples.len() {
                break;
            }
            let end = (at + size).min(samples.len());
            out.extend(resampler.push(&samples[at..end]));
            at = end;
        }
        let want = golden(rate);
        assert_eq!(out.len(), want.len(), "{rate} Hz: count");
        for (i, (a, b)) in out.iter().zip(&want).enumerate() {
            assert_eq!(a.to_bits(), b.to_bits(), "{rate} Hz: sample {i}, {a} against {b}");
        }
    }
}
