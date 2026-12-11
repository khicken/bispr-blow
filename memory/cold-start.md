# Idle cold start (first dictation after ~10 idle minutes)

Last updated 2026-12-10

## Cause

1. **Our own idle timer freed the fast model.** `LocalEngine.idleUnload` (600 s, both platforms)
   dropped the resident model after ten minutes without a completion. The unified log shows
   `local model unloaded Qwen3-0.6B-MLX-4bit after idle` ten minutes after every burst. The next
   key-down ran `LLMCleaner.prepare` -> full `warmUp`: model load 530-1234 ms plus two warm
   completions (~450 + ~520 ms), about 1.6-2.3 s. A dictation released inside that window waited
   for all of it.
2. **The warm-up left the wrong prompt prefix cached.** `warmUp` always warmed lowTouch (coding)
   last, so the KV cache held the coding prefix. 234 of 252 dictations over 8 words in
   history.json were general (Claude desktop), so the first dictation after every warm-up
   (launch, idle reload, post-escalation re-warm) paid a full re-prefill of the general prefix.
3. **Parakeet is slower after idle** (weak evidence): transcribe mean 279 ms for the first
   dictation after an unload (n=5) vs 140 ms warm (n=31), dictations under 12 s. No code unloads
   it; cause unknown (ANE/CoreML power state or memory compression).

Not the cause: the ~3 s outliers in the log (llm=2895-3255 ms) are escalations to
Qwen3-1.7B. They clustered after idle by coincidence. The 0.6B truncates those exact transcripts
4 of 4 times whether or not the prefix cache was switched (see evidence), so it is a cleanup
quality issue, owned by the prompts work, not cold start. Mic start after idle was 76-85 ms
(`activation` lines), no problem there. App Nap was not investigated further: nothing slow
lands on a timer.

## Evidence

- Log: `/usr/bin/log show --predicate 'subsystem == "com.bisprblow.app"' --last 7d`.
  First LLM call after a warm-up: 444, 546, 606, 639 ms; steady state 100-260 ms.
- Controlled run with the installed binary's `--complete` seam (one process, NDJSON): warm a
  prefix, then clean a real general transcript, 5 transcripts x 4 reps.
  - Switched (lowTouch warmed, general dictation): 404-635 ms.
  - Unswitched (general warmed): 66-241 ms. Output text byte-identical between conditions.
  - So the KV-cache trim is correct; a switch costs +330-420 ms.
- One dictation came 9.8 min after a warm-up with the model still resident (15:56:44): llm=606
  ms, which the prefix switch alone explains. No sign of the OS paging out MLX weights at that
  idle length.
- Weight sizes: Qwen3-0.6B-MLX-4bit 335 MB, Qwen3-1.7B-MLX-8bit 1.83 GB.

## Fix (2026-12-10, uncommitted, not yet installed)

macOS:
- `LocalEngine.swift`: models under 1 GiB of safetensors are never freed for idleness
  (`keepResidentBytes`). The 1.7B still unloads after 600 s.
- `LLMCleaner.swift`: `lastLowTouch` remembers the prefix the last dictation used. `warmUp` warms
  that one last. `prepare` (key-down after an unload) warms only that one prefix.

Windows (not compiled here, no dotnet on the Mac):
- `LocalEngine.cs`: same 1 GiB keep-resident rule, using the GGUF file size.
- `LLMCleaner.cs`: `WarmUpAsync` warms `lastLowTouch` last and no longer resets it to true.
  `PrepareAsync` already warmed only the last-used prefix.

CLAUDE.md still says "lowTouch goes last on purpose". That line is now out of date. The order now
follows the last dictation, and lowTouch is last only before the first one.

## Open

- Not measured end to end in the installed app: needs `./build.sh`, then an idle of 10+ minutes
  and a short dictation. Expect no `unloaded` line, and llm near 100-250 ms.
- `--clean` cannot show the warm-order gain: a fresh `LLMCleaner` has no last dictation, so it
  still warms lowTouch last (511-793 ms new vs 510-540 ms installed, under build contention).
  The gain rests on the `--complete` A/B above. The default before the first dictation is still
  lowTouch, the documented choice, even though this user's traffic is 93% general.
- Self-check passed on the new build (2026-12-10).
- Parakeet +140 ms after idle: cause unverified, not fixed.
- Windows: working-set trimming or paging of mmap'd GGUF weights on a CPU-only machine was not
  checked. `UseMemoryLock` is the lever if it shows up.
- Accurate mode (1.7B) still unloads after 10 min, so it still pays a ~1 s load at key-down.
- Escalation costs ~3 s each time (1.7B load ~1 s + generation), and the 0.6B truncates some
  short general transcripts deterministically. Owned by the prompts and quality work.
