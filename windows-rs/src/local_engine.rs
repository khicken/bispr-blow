// In-process cleanup: GGUF through llama.cpp. The only file that talks to it.

use std::ffi::{CStr, CString};
use std::path::Path;
use std::ptr;
use std::sync::atomic::{AtomicBool, Ordering};

use anyhow::{Result, anyhow, bail};
use serde::{Deserialize, Serialize};

use crate::draft_cursor::{self, DraftCursor};
use crate::native::{self, Llama, llama_batch, llama_chat_message, llama_context, llama_model, llama_vocab};
use crate::native::{ggml_type_GGML_TYPE_F16, llama_load_mode_LLAMA_LOAD_MODE_NONE};

#[derive(Deserialize, Serialize)]
pub struct ChatMessage {
    pub role: String,
    pub content: String,
}

pub struct LocalEngine {
    api: &'static Llama,
    model: *mut llama_model,
    context: *mut llama_context,
    vocab: *const llama_vocab,
    template: CString,
    thinks: bool,
    // Whether the model runs on the graphics card rather than the CPU.
    pub on_gpu: bool,
    // The tokens the KV cache holds for sequence 0, position i = token i.
    cached: Vec<i32>,
}

// Nothing in llama.cpp is tied to the thread that made it.
unsafe impl Send for LocalEngine {}

// Bounds a model that starts looping. The context also has to hold the few-shot prefix.
const MAX_TOKENS: usize = 2048;
const CONTEXT_SIZE: u32 = 6144;
const BATCH: usize = 512;

impl LocalEngine {
    pub fn load(model: &Path) -> Result<Self> {
        let api = native::llama()?;
        let name = model.file_stem().unwrap_or_default().to_string_lossy().to_lowercase();
        let mut engine = Self {
            api,
            model: ptr::null_mut(),
            context: ptr::null_mut(),
            vocab: ptr::null(),
            template: CString::default(),
            thinks: name.contains("qwen3"),
            on_gpu: false,
            cached: Vec::new(),
        };
        let path = CString::new(model.to_string_lossy().as_bytes())?;
        if unsafe { engine.api.llama_supports_gpu_offload() } {
            // Out of video memory, or a driver that refuses: the CPU is slower, not broken.
            engine.on_gpu = engine.open(&path, true).inspect_err(|e| eprintln!("GPU load failed ({e})")).is_ok();
        }
        if !engine.on_gpu {
            engine.open(&path, false)?;
        }
        Ok(engine)
    }

    fn open(&mut self, path: &CStr, gpu: bool) -> Result<()> {
        self.free();
        let api = self.api;
        unsafe {
            let mut params = api.llama_model_default_params();
            params.n_gpu_layers = if gpu { 99 } else { 0 };
            params.load_mode = llama_load_mode_LLAMA_LOAD_MODE_NONE;
            self.model = api.llama_model_load_from_file(path.as_ptr(), params);
            if self.model.is_null() {
                bail!("the model did not load");
            }

            // With every layer on the GPU the CPU only feeds it, so two threads, and the cores stay free
            // for speech recognition, which runs beside it.
            let cores = std::thread::available_parallelism().map_or(2, |n| n.get() as i32);
            let threads = if gpu { 2 } else { (cores / 2).max(1) };
            let mut params = api.llama_context_default_params();
            params.n_ctx = CONTEXT_SIZE;
            params.n_batch = BATCH as u32;
            params.n_ubatch = BATCH as u32;
            params.n_seq_max = 1;
            params.n_threads = threads;
            params.n_threads_batch = threads;
            params.type_k = ggml_type_GGML_TYPE_F16;
            params.type_v = ggml_type_GGML_TYPE_F16;
            params.offload_kqv = true;
            params.kv_unified = true;
            self.context = api.llama_init_from_model(self.model, params);
            if self.context.is_null() {
                bail!("no context for the model");
            }

            self.vocab = api.llama_model_get_vocab(self.model);
            let template = api.llama_model_chat_template(self.model, ptr::null());
            if template.is_null() {
                bail!("the model has no chat template");
            }
            self.template = CStr::from_ptr(template).to_owned();
        }
        Ok(())
    }

    // Decodes the static part of a prompt into the KV cache, so the first dictation prefills only its
    // own tail.
    pub fn warm(&mut self, prefix: &[ChatMessage]) -> Result<()> {
        let tokens = self.prompt(prefix, false)?;
        self.prefill(&tokens, tokens.len(), &AtomicBool::new(false)).map(drop)
    }

    // One completion. Each prompt is compared token by token with what the KV cache holds; only the tail
    // past the first difference is decoded. Matching on text instead never hits, because the cache also
    // holds the last reply. `draft` is text the reply is likely to repeat; it changes the speed, not what
    // the model picks: a cleanup is mostly its transcript copied out, so each step decodes the next token
    // together with the ones expected after it, and keeps the run the model itself would have picked. None if `stop` was set on the way: the next
    // completion waits for this one, so a reply nobody wants any more has to end.
    pub fn complete(&mut self, messages: &[ChatMessage], draft: &str, stop: &AtomicBool) -> Result<Option<String>> {
        self.generate(messages, draft, stop).inspect_err(|_| self.reset())
    }

    fn generate(&mut self, messages: &[ChatMessage], draft: &str, stop: &AtomicBool) -> Result<Option<String>> {
        let prompt = self.prompt(messages, true)?;
        let room = CONTEXT_SIZE as usize - prompt.len().min(CONTEXT_SIZE as usize);
        if room < 64 {
            bail!("The prompt is {} tokens, too long for the context.", prompt.len());
        }

        // The last prompt token is always decoded: the first reply token is picked from its logits.
        let Some(mut token) = self.prefill(&prompt, prompt.len() - 1, stop)? else { return Ok(None) };
        let mut guesses = DraftCursor::new(self.tokenize(draft, false)?, |t| self.text(&[t]));
        let mut reply = Vec::new();
        let limit = MAX_TOKENS.min(room - draft_cursor::LARGEST);
        while reply.len() < limit && !unsafe { self.api.llama_vocab_is_eog(self.vocab, token) } {
            if stop.load(Ordering::Relaxed) {
                return Ok(None);
            }
            reply.push(token);
            guesses.accept(token, &self.text(&[token]));
            let mut step = vec![token];
            step.extend(guesses.next());
            self.decode(&step, true)?;
            let guess = &step[1..];

            let mut right = 0;
            token = self.best(0)?;
            while guess.get(right) == Some(&token) {
                reply.push(token);
                guesses.accept(token, &self.text(&[token]));
                right += 1;
                token = self.best(right)?;
            }
            guesses.checked(right == guess.len());
            if right < guess.len() && !self.trim(self.cached.len() - guess.len() + right) {
                bail!("the draft could not be removed from the cache");
            }
        }
        Ok(Some(self.text(&reply)))
    }

    // Brings the KV cache to `tokens`, keeping at most `max_keep` of what it already holds, and returns
    // the model's pick for what comes next, or None if stopped.
    fn prefill(&mut self, tokens: &[i32], max_keep: usize, stop: &AtomicBool) -> Result<Option<i32>> {
        let mut keep = tokens[..max_keep].iter().zip(&self.cached).take_while(|(a, b)| a == b).count();
        if keep < self.cached.len() && !self.trim(keep) {
            keep = 0;
        }
        let mut last = 0;
        for part in tokens[keep..].chunks(BATCH) {
            if stop.load(Ordering::Relaxed) {
                return Ok(None);
            }
            self.decode(part, false)?;
            last = part.len() - 1;
        }
        if keep == tokens.len() { Ok(Some(0)) } else { self.best(last).map(Some) }
    }

    // `every`: keep the logits of every token, not only the last.
    fn decode(&mut self, tokens: &[i32], every: bool) -> Result<()> {
        let count = tokens.len();
        let mut token = tokens.to_vec();
        let mut position: Vec<i32> = (self.cached.len() as i32..).take(count).collect();
        let mut sequences = vec![1; count];
        let mut zero = 0;
        let mut sequence = vec![&raw mut zero; count];
        let mut logits = vec![every as i8; count];
        logits[count - 1] = 1;
        let batch = llama_batch {
            n_tokens: count as i32,
            token: token.as_mut_ptr(),
            embd: ptr::null_mut(),
            pos: position.as_mut_ptr(),
            n_seq_id: sequences.as_mut_ptr(),
            seq_id: sequence.as_mut_ptr(),
            logits: logits.as_mut_ptr(),
        };
        match unsafe { self.api.llama_decode(self.context, batch) } {
            0 => self.cached.extend_from_slice(tokens),
            code => bail!("llama decode failed: {code}"),
        }
        Ok(())
    }

    // The most likely token, the first of equals. In two passes, because the compiler turns each into
    // vector code: a step looks at up to 33 rows of 151,936.
    fn best(&self, row: usize) -> Result<i32> {
        let logits = unsafe {
            let count = self.api.llama_vocab_n_tokens(self.vocab) as usize;
            let row = self.api.llama_get_logits_ith(self.context, row as i32);
            if row.is_null() {
                bail!("no logits");
            }
            std::slice::from_raw_parts(row, count)
        };
        let mut lanes = [f32::NEG_INFINITY; 16];
        for chunk in logits.chunks(16) {
            for (lane, &value) in lanes.iter_mut().zip(chunk) {
                *lane = if value > *lane { value } else { *lane };
            }
        }
        let most = lanes.into_iter().fold(f32::NEG_INFINITY, f32::max);
        logits.iter().position(|&value| value == most).map(|i| i as i32).ok_or_else(|| anyhow!("no usable logits"))
    }

    // Cuts the KV cache back to its first `keep` tokens. A refused trim must never leave stale positions,
    // so the cache is checked and dropped whole, and this is false, if it did not shrink.
    fn trim(&mut self, keep: usize) -> bool {
        let api = self.api;
        let left = unsafe {
            let memory = api.llama_get_memory(self.context);
            api.llama_memory_seq_rm(memory, 0, keep as i32, -1);
            api.llama_memory_seq_pos_max(memory, 0)
        };
        self.cached.truncate(keep);
        if left < keep as i32 {
            return true;
        }
        self.reset();
        false
    }

    fn reset(&mut self) {
        let api = self.api;
        unsafe { api.llama_memory_clear(api.llama_get_memory(self.context), true) };
        self.cached.clear();
    }

    // The model's own chat template. Without the assistant header it renders a prefix of the full prompt,
    // which is what `warm` needs.
    fn prompt(&self, messages: &[ChatMessage], assistant: bool) -> Result<Vec<i32>> {
        let texts: Vec<(CString, CString)> = messages
            .iter()
            .map(|m| Ok((CString::new(m.role.as_str())?, CString::new(m.content.as_str())?)))
            .collect::<Result<_>>()?;
        let chat: Vec<llama_chat_message> =
            texts.iter().map(|(r, c)| llama_chat_message { role: r.as_ptr(), content: c.as_ptr() }).collect();
        let mut text = vec![0u8; 256 + 2 * messages.iter().map(|m| m.role.len() + m.content.len()).sum::<usize>()];
        loop {
            let length = unsafe {
                let out = text.as_mut_ptr().cast();
                let api = self.api;
                api.llama_chat_apply_template(self.template.as_ptr(), chat.as_ptr(), chat.len(), assistant, out, text.len() as i32)
            };
            let length = usize::try_from(length).map_err(|_| anyhow!("the chat template is not supported"))?;
            let fits = length <= text.len();
            text.resize(length, 0);
            if fits {
                break;
            }
        }
        // Qwen3's own way to turn reasoning off: the reply starts after an empty think block. Left to
        // write the block itself it spent four steps on every reply, and once filled it for 6 seconds.
        if assistant && self.thinks {
            text.extend_from_slice(b"<think>\n\n</think>\n\n");
        }
        self.tokenize(std::str::from_utf8(&text)?, true)
    }

    fn tokenize(&self, text: &str, special: bool) -> Result<Vec<i32>> {
        let mut tokens = vec![0; text.len()];
        let count = unsafe {
            let (from, to) = (text.as_ptr().cast(), tokens.as_mut_ptr());
            self.api.llama_tokenize(self.vocab, from, text.len() as i32, to, tokens.len() as i32, false, special)
        };
        tokens.truncate(usize::try_from(count).map_err(|_| anyhow!("the text did not tokenize"))?);
        Ok(tokens)
    }

    fn text(&self, tokens: &[i32]) -> String {
        let mut bytes = Vec::new();
        let mut piece = [0u8; 256];
        for &token in tokens {
            let length = unsafe {
                let out = piece.as_mut_ptr().cast();
                self.api.llama_token_to_piece(self.vocab, token, out, piece.len() as i32, 0, false)
            };
            bytes.extend_from_slice(&piece[..length.max(0) as usize]);
        }
        String::from_utf8_lossy(&bytes).into_owned()
    }

    fn free(&mut self) {
        self.cached.clear();
        unsafe {
            if !self.context.is_null() {
                self.api.llama_free(self.context);
            }
            if !self.model.is_null() {
                self.api.llama_model_free(self.model);
            }
        }
        self.context = ptr::null_mut();
        self.model = ptr::null_mut();
    }
}

impl Drop for LocalEngine {
    fn drop(&mut self) {
        self.free();
    }
}
