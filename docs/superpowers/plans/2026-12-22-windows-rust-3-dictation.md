# Windows Rust rewrite, step 3: dictation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task.

**Goal:** the Rust app dictates by hand: shortcut, microphone, recognition, cleanup, insertion, pill, tray.

**Architecture:** the controller lives on the Slint UI thread. Hooks, capture, recognition, cleanup and
UI Automation run on plain `std` threads and hand results back with `slint::invoke_from_event_loop`. No
async runtime. Settings are one shared store that notifies the UI of changes.

**Spec:** `docs/superpowers/specs/2026-12-21-windows-rust-rewrite-design.md`. The C# file of the same name
is the specification for each Rust file, including every constant, log line and notice.

## Global constraints

- `settings.json` and `history.json` written by Rust must open in v0.3.02, field for field. That includes the
  `Display` field C# writes on each shortcut, and `Flags` as `"Ctrl, Win"`. Reading ignores `Display`.
- Models and `log.txt` stay in `%LOCALAPPDATA%\BisprBlow`. Same mutex, pipe and command-line JSON.
- Log counts and timings, never what was said.
- Two apps with keyboard hooks must not run at once: close the installed app for hook tests, then start it again.
- Downloads go through a small WinHTTP wrapper: it follows the system proxy and adds almost no size.

## Tasks

- [ ] **1. Shared pieces, first and alone.** `log.rs` (paths, log halved past 2 MB, activation trace), all of
  `app_settings.rs` (today it only reads the dictionary fields), `history_store.rs`, `shortcut.rs`, and the
  extra `windows` features. Proof: HistoryRoundTrip and CheckShortcuts pass in `--self-check`; a settings
  file saved by Rust loads in the C# build and comes back with the same values.

Tasks 2 to 5 touch separate files and can run at the same time after task 1.

- [ ] **2. Shortcuts.** `shortcut_monitor.rs`, `permissions.rs`. Proof: CheckGestures passes.
- [ ] **3. Microphone and recognition.** `audio_recorder.rs`, `ParakeetStream` in `parakeet.rs`, the session in
  `transcriber.rs`, `--mic-check`, `--transcribe`. Proof: same text as C# on the clips in `windows/bench`.
- [ ] **4. Cleanup.** The model host in `local_engine.rs`, the deadline, escalation and warm-up in
  `llm_cleaner.rs`, `model_downloader.rs`, `--clean`, `--complete`, `--list-models`, `--download-*`. Proof: same
  text as C# on `bench/cases.json`, except where C# differs from itself.
- [ ] **5. The app in front.** `text_inserter.rs`, reading in `context_detector.rs`, watching in
  `correction_watcher.rs`, `screen_elements.rs`, `--dump-elements`. Proof: 30 of 30 pastes land and the
  clipboard comes back.
- [ ] **6. Controller and app.** `dictation_controller.rs`, all pill anchors and motion, toast, placement, tray,
  pipe, single instance, power-throttling opt-out, `--bench`. Remove `bin/proof.rs`. Proof: the pill anchor
  checks pass, and real dictation works in a browser, terminal, editor and chat app.
- [ ] **7. Review and push.** Full build, clippy, self-check, installed size, `--bench` against C#, then the
  review in `CLAUDE.md`.

Voice commands belong to step 5 of the rewrite, and update checks to step 6.

## Review focus

- The microphone is unplugged mid-dictation: words captured so far are kept or the user is told.
- The clipboard holds an image or files, or is busy: it comes back unchanged.
- No graphics card, or no model on disk: rules clean the text and it still lands.
- Settings are damaged or come from an older version: defaults load and the app starts.
- A shortcut is released while another key is held, or across sleep: no stuck recording.
