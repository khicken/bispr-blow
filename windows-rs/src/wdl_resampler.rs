// The path through the Cockos WDL resampler that the C# app uses, ported from NAudio's WdlResampler.cs:
// mono, linear interpolation, two IIR stages, driven by the input. This is an altered version. The
// samples it makes must stay bit for bit the same as NAudio's, or transcripts change: tests/resampler.rs.
//
// Original WDL License:
//     Copyright (C) 2005 and later Cockos Incorporated
//     Portions copyright other contributors, see each source file for more information
//     Ported to C# for NAudio by Mark Heath, used in NAudio with permission from Justin Frankel
//
//     This software is provided 'as-is', without any express or implied
//     warranty.  In no event will the authors be held liable for any damages
//     arising from the use of this software.
//
//     Permission is granted to anyone to use this software for any purpose,
//     including commercial applications, and to alter it and redistribute it
//     freely, subject to the following restrictions:
//
//     1. The origin of this software must not be misrepresented; you must not
//        claim that you wrote the original software. If you use this software
//        in a product, an acknowledgment in the product documentation would be
//        appreciated but is not required.
//     2. Altered source versions must be plainly marked as such, and must not be
//        misrepresented as being the original software.
//     3. This notice may not be removed or altered from any source distribution.

use std::f64::consts::PI;

const STAGES: usize = 2;
// NAudio's defaults are floats, widened where they are used.
const FILTER_POS: f32 = 0.693;
const FILTER_Q: f32 = 0.707;

pub struct WdlResampler {
    ratio: f64,
    position: f64,
    buffered: Vec<f32>,
    filter: Filter,
}

impl WdlResampler {
    pub fn new(rate_in: u32, rate_out: u32) -> Self {
        let ratio = rate_in as f64 / rate_out as f64;
        let cutoff = if ratio > 1.0 { 1.0 / ratio } else { ratio };
        Self { ratio, position: 0.0, buffered: Vec::new(), filter: Filter::new(cutoff * FILTER_POS as f64, FILTER_Q as f64) }
    }

    // Carries its position and filter state from one call to the next.
    pub fn push(&mut self, input: &[f32]) -> Vec<f32> {
        let start = self.buffered.len();
        self.buffered.extend_from_slice(input);
        if self.ratio > 1.0 {
            self.filter.apply(&mut self.buffered[start..]);
        }

        let mut out = Vec::with_capacity((input.len() as f64 / self.ratio) as usize + 1);
        let mut at = self.position;
        while at as usize + 1 < self.buffered.len() {
            let i = at as usize;
            let part = at - i as f64;
            out.push((self.buffered[i] as f64 * (1.0 - part) + self.buffered[i + 1] as f64 * part) as f32);
            at += self.ratio;
        }
        if self.ratio < 1.0 {
            self.filter.apply(&mut out);
        }

        let used = (at as usize).min(self.buffered.len());
        self.position = at - used as f64;
        self.buffered.drain(..used);
        out
    }
}

struct Filter {
    b0: f64,
    b1: f64,
    b2: f64,
    a1: f64,
    a2: f64,
    history: [[f64; 4]; STAGES],
}

impl Filter {
    fn new(cutoff: f64, q: f64) -> Self {
        let angle = cutoff * PI;
        let (cos, alpha) = (angle.cos(), angle.sin() / (2.0 * q));
        let scale = 1.0 / (1.0 + alpha);
        let b1 = (1.0 - cos) * scale;
        let half = b1 * 0.5;
        Self { b0: half, b1, b2: half, a1: -2.0 * cos * scale, a2: (1.0 - alpha) * scale, history: [[0.0; 4]; STAGES] }
    }

    fn apply(&mut self, samples: &mut [f32]) {
        for h in &mut self.history {
            for sample in samples.iter_mut() {
                let x = *sample as f64;
                let y = x * self.b0 + h[0] * self.b1 + h[1] * self.b2 - h[2] * self.a1 - h[3] * self.a2;
                // A subnormal in the feedback path would stall it.
                let y = if y.is_subnormal() { 0.0 } else { y };
                *h = [x, h[0], y, h[2]];
                *sample = y as f32;
            }
        }
    }
}
