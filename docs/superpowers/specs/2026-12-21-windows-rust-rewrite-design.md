# Windows app in Rust, with a native window

Status: waiting for Kaleb's approval. Nothing is built yet.

## Why

Kaleb asked for the frontend, and maybe the backend, in Rust "to maximize speed/reduce size/etc", and on
2026-12-21 picked Rust with a native window (Slint) after seeing the alternatives and that dictation
itself will not get noticeably faster.

What it buys is size. v0.3.02 installs 303 MB. About 96 MB is the speech and cleanup engines plus the
word list; nearly all the rest is .NET and its window toolkit, which the rewrite removes.

## Goals

| | v0.3.02 | Rust release |
|---|---|---|
| Installed size, without models | 303 MB | 125 MB or less |
| Release to text, same clips, same PC, same sitting | baseline | no slower, beyond run-to-run noise |
| Transcripts and cleaned text, same input | baseline | identical (see Proof) |
| Memory with no model loaded | measure first | lower |
| Launch to usable shortcut, models already on disk | measure first | no slower |

- Every feature of the version it replaces, with the same words on screen and the same look.
- A person on v0.3.02 or later gets it through the normal update and notices nothing except the size. Settings,
  history, themes, models, sign-in, shortcuts and "Start with Windows" carry over untouched.

## Not goals

- Faster dictation. The models are already native code; estimate 0 to 5 ms.
- New features or a new look. A fix found on the way is noted, not slipped in.
- The Mac app. No shared Rust core either: that is a separate decision.
- New models, other engine versions, ARM64, code signing.

**It has failed if** someone loses settings, history or words, or if text at the cursor gets worse, even
if the app is a third of the size.

## Approaches

| | Trade-off |
|---|---|
| **Rust with a native window (Slint). Picked by Kaleb.** | Smallest while running. Every screen is rewritten |
| Rust with a web-page window (Tauri) | Easier screens, but the web view adds about 113 MB of memory to an app that is always running |
| Keep C# and trim the build | About 235 MB, no rewrite, a day of work |

## How it is built

The current C# app is the specification. Where this document is silent, do what `windows/` does, and what
the rules in `CLAUDE.md` say.

**Place and names.** A Cargo project in `windows-rs/`, one Rust file per C# file with the same name in
snake case, so the Mac, C# and Rust versions stay easy to compare. When the Rust release ships and holds,
`windows-rs/` replaces `windows/` and the C# code goes, in one commit. "Holds" means two weeks and one
further Rust release without needing the way back below. Git keeps the history.

**Engines: the exact same files.** The app loads the same `llama.dll`, `ggml*.dll`, `onnxruntime.dll` and
`sherpa-onnx-c-api.dll` v0.3.02 ships, through a thin binding to their C interfaces, instead of
compiling newer ones through a Rust wrapper. Same engines mean text can be compared exactly, and the
build needs no GPU toolkit. The build script takes them from the same NuGet packages, checked by hash.
Backend choice stays: Vulkan first, then the best CPU build the processor supports. `mtmd.dll` is dropped
if nothing loads it. The build of `llama.dll` fixes the header version the binding must use.

**Ported line for line:** the prompts, guards, rules, respeller, `DraftCursor`, `ParakeetStream` and its
resampler. NAudio's `WdlResampler` must be ported rather than swapped for a Rust one, because another
filter changes the samples and so can change the transcript.

**Threads.** One UI thread runs Slint. The keyboard and mouse hooks keep a thread of their own that does
nothing but hand events on. Capture, recognition and cleanup each keep off the UI thread, as now. The
process keeps v0.3.02's opt-out from Windows power throttling.

**Windows parts.** Microsoft's `windows` crate for hooks, clipboard, SendInput, UI Automation, WASAPI,
DPAPI and the registry. Slint's own tray icon and menu.

**The window.** Slint 1.19 or later with the Skia renderer, for text quality, shadows and colour emoji.
All seven themes and custom themes come from one palette table. Icons and wallpapers stay drawn in code.
Screens: Home, History, Dictionary, Team, Styles, Settings with shortcuts, theme editor and account, plus
the clear-history dialog. Screen readers must reach every control that they reach today.

**The pill** must never take focus from the app being typed in, stays above other windows, and is
transparent outside the capsule. It keeps today's positions, rotation, motion and buttons. One agreed
difference: it respects the system's reduced-motion setting, which today only the dashboard does. If Slint cannot do this well, only the pill is drawn directly with
Direct2D; the dashboard stays Slint.

## What must not change

These are contracts with installs already on people's PCs:

- `settings.json`, `history.json`, custom themes and the `launched` marker in `%APPDATA%\BisprBlow`, field
  for field. A file the Rust app writes must open in v0.3.02, so going back works. v0.3.02 drops
  fields it does not know when it saves, so the Rust app adds no setting that matters to that file.
- The cloud session file: same path, same JSON, same DPAPI user scope, so nobody signs in again.
- Models, `log.txt` and `update\` in `%LOCALAPPDATA%\BisprBlow`.
- The mutex `Local\com.bisprblow.app`, the `bisprblow-<user SID>` pipe, the `bisprblow://` link and the Run entry.
- `BisprBlow.exe` at the root of `BisprBlow-Windows.zip`, with a ProductVersion equal to the tag. The
  installed updater refuses anything else.
- The installer's AppId and folder.
- Every command-line flag in `Program.cs`, with the same JSON, because the bench scripts read it.

## Updating from the C# app

The updater already installed copies new files over old ones and never deletes. Unhandled, people would keep
200 MB of .NET files and gain nothing. So:

- The release carries a list of the files the C# releases shipped and the Rust one does not. On its first
  launch from the install folder, once the update script has finished, the app deletes exactly those.
- It never deletes by pattern, and never a file that is not on the list. A file it cannot delete is tried
  again at the next launch and never blocks startup.
- The installer removes the same list, for people who run it over an old copy.
- Going back, for one person: run v0.3.02's `BisprBlow-Setup.exe` (the first release that has one) and turn
  off "Check for updates", or the next quit brings the Rust version back. That has to be tested.
- Going back, for everyone: publish the C# app again under the next number. That is why `windows/` and its
  release job stay until the Rust version has held.

## Order of work

1. **Prove the risky parts**, in a small program: the pill over a real editor without taking focus, at
   100% and 150% scaling and on a second monitor; the ported resampler against
   NAudio's, sample for sample, on 44.1 and 48 kHz audio; one dictation through both engines with text
   identical to v0.3.02; and the size of the result. If the engine text differs, the size goes over 125 MB or no
   pill works, stop and bring it to Kaleb.
2. **Text logic**: prompts, guards, rules, vocabulary, and the self-check.
3. **Dictation**: capture, recognition, cleanup, shortcuts, insertion, pill, tray. Usable by hand here.
4. **Dashboard**, themes, history, dictionary, settings.
5. **Accounts**, sync, team, leaderboard, voice commands, import.
6. **Update, installer, release build**, then the proof below.

Until it ships, fixes to the Windows app go into C# and are added to a list the Rust version must also
meet. Work is pushed to main as it goes; nothing in `windows-rs/` reaches users before step 6.

## Proof before release

- **Self-check**: every check in the C# `--self-check`, ported, passing.
- **Same text**: both apps given the same input through `--vocab`, `--finish`, `--print-prompt`,
  `--transcribe` and `--clean`. The first three must match exactly. For the two that run a model, a
  difference is allowed only where v0.3.02 also differs from itself between runs. Cases are the bench
  cases, the clips in `windows/bench`, and before release the 28 clips of Kaleb's own voice, which are
  only on his Mac (`bench/asr/clips`) and which he copies over. The clips here are a synthetic voice.
  Kaleb's own history is used only on his PC and never committed.
- **Same speed**: `--bench` on both, in turn, in one sitting, models warm.
- **Same look**: screenshots of every screen in every theme, side by side.
- **Real use**: dictation into a browser, a terminal, an editor and a chat app; the clipboard comes back;
  30 of 30 pastes arrive; unplugging the microphone, sleep and wake, and no graphics card all behave.
- **Real update**: the shipped v0.3.02 only looks at the real release address, so the test uses v0.3.02 built
  from its tag with that one address changed. It updates itself to the Rust build; settings and
  sign-in survive, leftovers are gone, the size is right. Then a fresh install, an uninstall, and going back.
- Kaleb uses it as his only copy for a few days before it goes out to everyone.

Release number: the next one in line, by the usual rule.

## Kaleb's call: crediting Slint

Slint is free for this app on one condition: a visible credit. The choices are its "Made with Slint" badge
on a public web page, easy for visitors to find, or its credit on an About screen in the app. That
goes against the rule that user-facing text names no other product, so it needs his exception.

**Proposed: the badge at the bottom of the BisprBlow page on the website, nothing in the app.** The way
round it is to license the Windows download under GPL-3.0 rather than MIT, which needs no badge.

## Left to the builder

Crate choices beyond those named, internal structure, HTTP and JSON libraries, how animations are written,
and the build scripts, as long as the size, contracts and proof above hold.

## Sources

Sizes measured on this PC, 2026-12-21. Tauri memory and other options: research notes of 2026-12-10.
Slint: [1.19 changelog](https://github.com/slint-ui/slint/blob/v1.19.1/CHANGELOG.md) (tray icon, transparent
windows on Windows fixed), [license 2.0](https://github.com/slint-ui/slint/blob/v1.19.1/LICENSES/LicenseRef-Slint-Royalty-free-2.0.md).
