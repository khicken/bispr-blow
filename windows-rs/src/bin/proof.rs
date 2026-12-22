// Drives the engines and the pill for step 1 of the rewrite, before there is an app. Goes when the
// app's own command line can do the same.

use std::cell::Cell;
use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::atomic::AtomicBool;
use std::time::{Duration, Instant};

use anyhow::{Result, bail};
use bisprblow::{local_engine::{ChatMessage, LocalEngine}, parakeet::{self, Parakeet}, pill::{Phase, RecordingPill, hwnd}, wdl_resampler::WdlResampler};
use serde_json::json;
use slint::{Timer, TimerMode};

fn main() -> Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("complete") => complete(),
        Some("transcribe") => transcribe(&args[1..]),
        Some("pill") => show_pill(&args[1..]),
        _ => bail!("proof complete | transcribe <wav>... | pill [cycles | idle | recording | locked | processing]"),
    }
}

fn models() -> PathBuf {
    PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap_or_default()).join(r"BisprBlow\models")
}

// The same lines in and out as `BisprBlow.exe --complete`.
fn complete() -> Result<()> {
    let mut loaded: Option<(String, LocalEngine)> = None;
    for line in std::io::stdin().lock().lines() {
        let mut request: serde_json::Value = serde_json::from_str(&line?)?;
        let model = request["model"].as_str().unwrap_or_default().to_owned();
        let messages: Vec<ChatMessage> = serde_json::from_value(request["messages"].take())?;
        if loaded.as_ref().is_none_or(|(id, _)| *id != model) {
            drop(loaded.take());
            let started = Instant::now();
            let engine = LocalEngine::load(&models().join(format!("{model}.gguf")))?;
            eprintln!("{model} on the {} in {}ms", if engine.on_gpu { "GPU" } else { "CPU" }, started.elapsed().as_millis());
            loaded = Some((model, engine));
        }
        let Some((_, engine)) = &mut loaded else { continue };
        let started = Instant::now();
        let reply = engine.complete(&messages, request["draft"].as_str().unwrap_or_default(), &AtomicBool::new(false));
        let ms = started.elapsed().as_millis() as u64;
        println!("{}", match reply {
            Ok(content) => json!({ "content": content, "ms": ms }),
            Err(e) => json!({ "error": e.to_string(), "ms": ms }),
        });
        std::io::stdout().flush()?;
    }
    Ok(())
}

// Whole clips through the resampler, in the buffers a microphone would give, then the recognizer.
fn transcribe(paths: &[String]) -> Result<()> {
    let started = Instant::now();
    let parakeet = Parakeet::load(&models().join("parakeet-tdt-0.6b-v2-int8"))?;
    eprintln!("speech model in {}ms", started.elapsed().as_millis());
    for path in paths {
        let (samples, rate) = read_wav(Path::new(path))?;
        let mut resampler = WdlResampler::new(rate, parakeet::RATE);
        let mut audio = Vec::new();
        for buffer in samples.chunks(rate as usize / 10) {
            audio.extend(resampler.push(buffer));
        }
        let started = Instant::now();
        let text = parakeet.transcribe(&audio);
        println!("{}", json!({ "file": Path::new(path).file_name().map(|n| n.to_string_lossy()),
            "samples": audio.len(), "text": text, "ms": started.elapsed().as_millis() as u64 }));
    }
    Ok(())
}

// 16-bit mono, which is what make-clips.ps1 writes.
fn read_wav(path: &Path) -> Result<(Vec<f32>, u32)> {
    let bytes = std::fs::read(path)?;
    let (mut at, mut rate) = (12, 0);
    while at + 8 <= bytes.len() {
        let size = u32::from_le_bytes(bytes[at + 4..at + 8].try_into()?) as usize;
        let body = &bytes[at + 8..bytes.len().min(at + 8 + size)];
        match &bytes[at..at + 4] {
            b"fmt " if body[2] != 1 || body[14] != 16 => bail!("only 16-bit mono"),
            b"fmt " => rate = u32::from_le_bytes(body[4..8].try_into()?),
            b"data" => return Ok((body.chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]]) as f32 / 32768.0).collect(), rate)),
            _ => {}
        }
        at += 8 + size + size % 2;
    }
    bail!("no audio in {}", path.display())
}

// Cycles through a dictation so many times and quits, or stays in one state until it is killed. Prints
// its window handle and every click it takes.
fn show_pill(args: &[String]) -> Result<()> {
    let which = args.first().map_or("20", String::as_str);
    let held = match which {
        "idle" => Some(Phase::Idle),
        "recording" => Some(Phase::Recording),
        "locked" => Some(Phase::Locked),
        "processing" => Some(Phase::Processing),
        _ => None,
    };
    RecordingPill::select_backend()?;
    let pill = Rc::new(RecordingPill::new()?);
    pill.ui.on_hands_free(|| println!("clicked hands-free"));
    pill.ui.on_open_home(|| println!("clicked home"));
    pill.ui.on_open_history(|| println!("clicked history"));
    pill.ui.on_stop(|| println!("clicked stop"));
    pill.ui.set_phase(held.unwrap_or(Phase::Idle));
    pill.show()?;

    let cycles: usize = if held.is_some() { usize::MAX } else { which.parse()? };
    let (started, last, announced) = (Instant::now(), Cell::new(Phase::Idle), Cell::new(false));
    let timer = Timer::default();
    timer.start(TimerMode::Repeated, Duration::from_millis(33), move || {
        if !announced.get() && let Some(window) = hwnd(&pill.ui) {
            announced.set(true);
            println!("window {}", window.0 as usize);
        }
        let ms = started.elapsed().as_millis() as usize;
        if held.is_none() {
            let phase = match ms % 1400 {
                0..400 => Phase::Idle,
                400..1000 => Phase::Recording,
                _ => Phase::Processing,
            };
            if last.replace(phase) != phase {
                pill.ui.set_phase(phase);
            }
        }
        if matches!(pill.ui.get_phase(), Phase::Recording | Phase::Locked) {
            pill.level(((ms as f32 / 90.0).sin() * (ms as f32 / 370.0).cos()).abs());
        }
        if ms / 1400 >= cycles {
            let _ = slint::quit_event_loop();
        }
    });
    slint::run_event_loop_until_quit()?;
    Ok(())
}
