// NVIDIA Parakeet TDT 0.6b v2 (int8) through sherpa-onnx on the CPU.

use std::ffi::{CStr, CString};
use std::path::Path;

use anyhow::{Result, bail};

use crate::native::{self, Sherpa, SherpaOnnxOfflineRecognizer, SherpaOnnxOfflineRecognizerConfig};

pub const RATE: u32 = 16_000;

pub struct Parakeet {
    api: &'static Sherpa,
    recognizer: *const SherpaOnnxOfflineRecognizer,
}

// The recognizer is not tied to the thread that made it.
unsafe impl Send for Parakeet {}

impl Parakeet {
    pub fn load(model: &Path) -> Result<Self> {
        let api = native::sherpa()?;
        let file = |name: &str| CString::new(model.join(name).to_string_lossy().as_bytes());
        let (encoder, decoder) = (file("encoder.int8.onnx")?, file("decoder.int8.onnx")?);
        let (joiner, tokens) = (file("joiner.int8.onnx")?, file("tokens.txt")?);
        let cores = std::thread::available_parallelism().map_or(4, |n| n.get());

        // The library reads zero, and no string, as "use the default".
        let mut config: SherpaOnnxOfflineRecognizerConfig = unsafe { std::mem::zeroed() };
        config.feat_config.sample_rate = RATE as i32;
        config.feat_config.feature_dim = 80;
        config.model_config.transducer.encoder = encoder.as_ptr();
        config.model_config.transducer.decoder = decoder.as_ptr();
        config.model_config.transducer.joiner = joiner.as_ptr();
        config.model_config.tokens = tokens.as_ptr();
        config.model_config.model_type = c"nemo_transducer".as_ptr();
        config.model_config.num_threads = (cores / 2).clamp(2, 8) as i32;
        config.decoding_method = c"greedy_search".as_ptr();
        let recognizer = unsafe { api.SherpaOnnxCreateOfflineRecognizer(&config) };
        if recognizer.is_null() {
            bail!("the speech model did not load");
        }
        let parakeet = Self { api, recognizer };
        // The first decode pays for its own setup; a second of silence keeps that off the first real
        // dictation.
        parakeet.transcribe(&vec![0.0; RATE as usize]);
        Ok(parakeet)
    }

    // `samples` is 16kHz mono. None is a failure; the words are lost, so the caller has to say so.
    pub fn transcribe(&self, samples: &[f32]) -> Option<String> {
        let api = self.api;
        unsafe {
            let stream = api.SherpaOnnxCreateOfflineStream(self.recognizer);
            if stream.is_null() {
                return None;
            }
            api.SherpaOnnxAcceptWaveformOffline(stream, RATE as i32, samples.as_ptr(), samples.len() as i32);
            api.SherpaOnnxDecodeOfflineStream(self.recognizer, stream);
            let result = api.SherpaOnnxGetOfflineStreamResult(stream);
            let text = (!result.is_null() && !(*result).text.is_null())
                .then(|| CStr::from_ptr((*result).text).to_string_lossy().trim().to_owned());
            api.SherpaOnnxDestroyOfflineRecognizerResult(result);
            api.SherpaOnnxDestroyOfflineStream(stream);
            text
        }
    }
}

impl Drop for Parakeet {
    fn drop(&mut self) {
        unsafe { self.api.SherpaOnnxDestroyOfflineRecognizer(self.recognizer) };
    }
}
