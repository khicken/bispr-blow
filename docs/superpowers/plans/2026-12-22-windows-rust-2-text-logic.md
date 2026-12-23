# Windows Rust rewrite, step 2: text logic

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Everything that decides which words reach the cursor, short of running a model, gives the same text in Rust as in v0.3.02.

**Architecture:** One Rust file per C# file, ported line for line, as functions with no state. A new `BisprBlow.exe` carries the command-line flags that need no model. The C# app is the reference: the same input goes through both and the output has to match.

**Tech Stack:** Rust 1.95, `fancy-regex` 0.22 (lookbehind and backreferences that ignore case), `unicode-segmentation`, `unicode-general-category`, `serde_json`.

**Spec:** `docs/superpowers/specs/2026-12-21-windows-rust-rewrite-design.md`

## Global Constraints

- The C# app is the specification, and it is not changed.
- "The first three must match exactly": `--vocab`, `--finish`, `--print-prompt`.
- "Kaleb's own history is used only on his PC and never committed."
- Installed size 125 MB or less. It was 118.2 MB after step 1.
- Nothing in `windows-rs/` reaches users before step 6.

## Where .NET and Rust disagree

| | .NET | What the port does |
|---|---|---|
| `$` | also matches before a last newline | plain `$`: every pattern takes the newline with `\s` or never sees one |
| Case | one character to one character: `ß` stays `ß` | `text::lower` and `text::upper`, never `to_lowercase` |
| Letter, capital, punctuation | Unicode general category | `unicode-general-category`, never `is_alphabetic` or `is_uppercase` |
| A reader's character | `StringInfo` | graphemes from `unicode-segmentation` |
| `Length` | UTF-16 units | `encode_utf16().count()` where a length is compared |

## Review Focus

- Curly quotes, accents, emoji and CJK next to a word being cleaned: only that word changes.
- A dictation that ends in a newline: the last filler still goes.
- `settings.json` missing, broken, or with a byte-order mark: the built-in words still apply, and the file is not touched.
- `Resources\words.txt` missing: respelling runs unguarded, as in C#, and says so on stderr.
- A 600-word dictation: the rules take no longer than in C#.

The comparison in task 4 covers the first, second and fifth. Tasks 1 and 3 cover the others.

## Tasks

### Task 1: Prompts, guards, rules, vocabulary

**Files:**
- Create in `windows-rs/src/`: `text.rs`, `llm_cleaner.rs`, `llm_cleaner_prompts.rs`, `llm_cleaner_guards.rs`, `llm_cleaner_rules.rs`, `llm_cleaner_vocabulary.rs`, `context_detector.rs` (`AppContext` only), `caret_join.rs`, `correction_watcher.rs` (`substitution` only), `transcriber.rs` (`without_pause_marks` only), `app_settings.rs` (reading what the text rules need)

**Interfaces:**
- Produces: `rule_clean(&str, corrections: bool) -> String`, `strip_fillers(&str, RepeatMode) -> String`, `numbered_list(&str) -> String`, `rejection(cleaned, raw, low_touch, &HashSet<String>) -> Option<&'static str>`, `apply_vocabulary(&str, &[String], &IndexMap<String, Vec<String>>) -> String`, `sanitize(&str, fallback) -> String`, `static_prefix(&[String], low_touch) -> Vec<ChatMessage>`, `AppSettings::load()`, `vocabulary() -> Vec<String>`

- [x] Port each file. The prompt and demonstration text is copied by script, not retyped.
- [x] `cargo clippy` gives no warnings.

### Task 2: Self-check

**Files:** Create `windows-rs/src/self_check.rs`, `windows-rs/src/self_check_text.rs`, `windows-rs/src/main.rs`

**Interfaces:**
- Produces: `self_check::run() -> i32`, the number of failures; the macros `that!` and `equal!`

- [x] Port every check whose code exists after task 1. The others move with their code:

| Check | Step |
|---|---|
| `HistoryRoundTrip`, `CheckShortcuts`, `CheckGestures`, `PillPlacement.SelfCheck` | 3 |
| `VoiceCommands`, `WisprImport.Corrections`, sync, sign-in, team dictionary | 5 |
| `VersionCompare`, `UpdateInstall` | 6 |

- [x] `BisprBlow.exe --self-check` prints `self-check passed` and exits 0. Break one rule on purpose and see it fail.

### Task 3: Command line

**Files:** Modify `windows-rs/src/main.rs`; modify `windows-rs/build.rs` to put `words.txt` beside the build

- [x] `--print-prompt`, `--vocab`, `--finish`, with the C# app's JSON. `--clean`, `--complete`, `--list-models` and the engine host move to step 3 with the rest of the cleanup call, because they need the model.
- [x] Settings missing, broken and with a byte-order mark each still give the built-in words.

### Task 4: Same text as the C# app

- [x] The same lines through both apps' own functions: Kaleb's history (raw and cleaned), the bench cases, the self-check texts, and at least 20,000 lines made by cutting and mixing those with fillers, numbers, list words, punctuation, accents, emoji and newlines. Every function that returns text or a verdict is compared. Zero differences, or each one explained here.
- [x] `--print-prompt`, `--vocab` and `--finish` through both programs.
- [x] Time for the rules on a 600-word dictation, both apps. Size of the program against step 1.

### Task 5: Review and push

- [x] Review subagent over the diff with the brief in `CLAUDE.md`, findings fixed, checks run again, pushed to main.

## Results, 2026-12-22

| Check | Result |
|---|---|
| Self-check | passes; with one rule broken it names both failing lines and exits 2 |
| Every text function, 120,000 lines made from history, bench cases and self-check texts | 126 lines differ, all for the reason below |
| `--print-prompt` | same values in the same order |
| `--vocab` | 8,000 lines the same |
| `--finish` | 106 of 106 the same |
| Settings missing, broken, with a byte-order mark | built-in words apply, file untouched |
| Rules on a 600-word dictation | 10 ms against 21 ms; the first one after launch 24 against 89 ms |
| Size | the program is 2.6 MB on its own, so the install folder stays under 121 MB. Limit 125 |

The 126 lines all hold a letter .NET and Rust class differently, and none is worth copying:

- `İ` equals `I` in .NET when case is ignored, so "I İ" was cut as a repeated word. Rust keeps both.
- `ſ` equals `s` in Rust when case is ignored, and not in .NET.
- .NET does not count letters above U+FFFF, or number letters such as `Ⅷ`, as part of a word. Rust does.

For later: `harmless` goes through the history on one thread, where C# uses all of them. It runs from step 5 on.

The JSON differs in one way that no reader sees: .NET also escapes characters such as `'` and `<`.
