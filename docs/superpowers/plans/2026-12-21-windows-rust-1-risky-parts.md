# Windows Rust rewrite, step 1: prove the risky parts

> **For agentic workers:** use superpowers:executing-plans. Tick the boxes as you go.

**Goal:** know, by measurement, whether the engines, the resampler, the pill and the size work in Rust,
before the rest is written.

**Architecture:** a Cargo project in `windows-rs/` with the real modules later steps keep, and one
throwaway binary, `proof`, that drives them. The engine DLLs are v0.3.02's own, loaded at run time through
generated bindings that are committed, so a build needs no clang or GPU toolkit.

**Tech stack:** Rust 1.95 (MSVC), which Slint 1.19 needs, slint ~1.19 (Skia, `unstable-winit-030`), windows, libloading.

**Spec:** `docs/superpowers/specs/2026-12-21-windows-rust-rewrite-design.md`

## Global constraints

- Installed size 125 MB or less, without models.
- LLamaSharp.Backend.Vulkan.Windows and .Cpu 0.30.0 (llama.cpp `815a2a5915f22ce6a760c676389c5dfe8535c08f`),
  sherpa-onnx 2.0.3. The same DLL bytes as v0.3.02.
- One Rust file per C# file, same name in snake case. The C# app is not changed.
- Never run two apps with keyboard hooks at once; `proof` installs none.
- **Stop and bring it to Kaleb** if text differs, the size is over 125 MB, or no pill works.

## Review focus

- Stereo or 44.1 kHz microphone: same samples as NAudio (task 1).
- Sample rate changing mid-dictation: a new resampler, no crash (task 1).
- No graphics card: the CPU engine loads and gives the CPU build's text (task 2).
- Pill shown while typing: the editor keeps focus and every keystroke (task 3).
- 150% scaling: sharp and in the right place (task 3).

## Task 1: resampler

**Files:** create `windows-rs/Cargo.toml`, `src/lib.rs`, `src/wdl_resampler.rs`, `tests/resampler.rs`,
`tests/data/`. Port of NAudio 3.3.0 `src/NAudio.Core/Dsp/WdlResampler.cs`, MIT, notice kept.

**Produces:** `WdlResampler::new()`, `set_mode(bool, i32, bool)`, `set_filter_parms(f32, f32)`,
`set_feed_mode(bool)`, `set_rates(f64, f64)`, `resample_prepare(usize, usize) -> (usize, &mut [f32])`,
`resample_out(&mut [f32], usize, usize, usize) -> usize`

- [x] Golden files from NAudio itself: a small C# program in scratch feeds noise plus a sweep, in uneven
      buffers, through the exact calls in `Parakeet.cs`, at 44100, 48000, 96000 and 8000 Hz.
- [x] Failing test `matches_naudio_at_every_rate`: same count, and every sample equal bit for bit.
- [x] Port until it passes. Commit.

## Task 2: engines

**Files:** create `src/native/{mod,llama,sherpa}.rs` (generated, allow-listed to what is called),
`src/local_engine.rs`, `src/draft_cursor.rs`, `src/parakeet.rs`, `src/bin/proof.rs`, `fetch-engines.ps1`.

**Produces:** `LocalEngine::load(&Path, gpu: bool)`, `complete(&[ChatMessage], draft: &str) -> Result<String>`,
`Parakeet::load(&Path)`, `transcribe(&[f32]) -> Option<String>`

- [x] `fetch-engines.ps1` takes the DLLs from the NuGet packages, checks SHA-256, lays them out as v0.3.02 does.
- [x] `proof complete` reads and prints the same JSON lines as `BisprBlow.exe --complete`; `proof transcribe`
      feeds whole WAVs through the resampler and recognizer.
- [x] Run both apps over every bench case on both models, on the GPU, and a sample on the CPU. Pass: same
      text, except a case where v0.3.02 differs from itself across runs.
- [x] Transcripts of the four clips in `windows/bench`: same text as a whole-clip decode in C#.
- [x] Commit.

## Task 3: pill

**Files:** create `ui/pill.slint`, `src/pill.rs`; `proof pill`.

- [x] Transparent, frameless, topmost, no taskbar entry, `WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW` before it is
      first shown. Capsule with the recording bars, processing dots, grow and shrink on a spring.
- [x] `proof pill` cycles idle, recording, processing beside a real editor while text is typed into it. Pass:
      the foreground window never changes and no character is lost, over 20 cycles.
- [x] Screenshots at this screen's scale and at 150% (`SLINT_SCALE_FACTOR`), over light and dark. No box,
      halo or black corners outside the capsule.
- [x] Clicks reach the pill's button, still without taking focus.
- [ ] A second monitor if one is connected; if not, say it is unproven.
- [x] Commit.

## Task 4: size and verdict

- [x] Release build with LTO, one codegen unit, stripped. Lay out a full install folder and measure it, plus
      memory with the pill up and no model.
- [x] Write the results into this file, then report.

## Results, 2026-12-21

Go. One PC, Windows 11, one 1920x1080 screen at 100%.

| Check | Result |
|---|---|
| Resampler | bit for bit NAudio at 8, 44.1, 48 and 96 kHz |
| Cleanup text, GPU | 29 of 29 the same on both models. Median 140 against 143 ms (0.6B), 222 against 225 ms (1.7B) |
| Cleanup text, CPU | 11 of 11 the same on the 0.6B. Speed not compared: both apps ran at once |
| Speech text | 4 of 4 clips the same |
| Pill | 20 cycles under typing: focus never moved, no character lost. All four buttons take a click without focus |
| Pill at 100% and 150% | sharp, no box or halo, light and dark |
| Install folder | 118.2 MB against 316.2 MB, limit 125. The app has more code to come |
| Pill up, no model | 142 MB working set, 203 MB private, about 0.4 s from start to window |

Not proven: a second monitor, a real display at another scale (150% was forced with SLINT_SCALE_FACTOR),
Windows 10, and the 28 voice clips, which are on the Mac.

For step 3: right-click menu, tooltips, the hover row growing from 0.86, side anchors, dragging, reduced
motion, and the logo in the home button.
