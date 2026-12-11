# Cleanup quality: filler "like", stutters, self-corrections

Last updated 2026-12-10

## Complaint
"I keep messing up my lines and sometimes say like, like — why is it not excluding 'like'?"
Users compare against a cloud competitor (Wispr Flow) whose cleanup reads as smarter.

## Measured (history.json, 500 dictations, 2026-12-10)
- Paths: 248 rules (247 of them are the <=8-word skip), 252 model (qwen3-0.6b, Fast).
- Almost all dictations come from the Claude desktop app (418/500), which is the polish path
  unless the window title says "Claude Code".
- Surviving in shipped text, before this change:
  - "like like" 1, sentence-initial restart "Like I/you're/why/make..." 7, "like" + adverb
    ("can like easily") 3, stutters ("simulation simulation", "that that", "I I'm") 9.
    All but one stutter were on the MODEL path.
  - bare "like" anywhere: 81 (77 model path). Most remaining are mid-sentence
    ("to like do the thing", "a pdf of like their site") and need meaning to tell from comparison.
  - "you know" 4, "I mean" 1 (model path).
- Escalations in the log (0.6b cut text, 1.7B retried, ~3 s): "Oh yes, absolutely. Um I sent the
  updated evals." (9 words), a 754-char ramble, a 355-char theme request. The 1.7B outputs still
  kept nearly every filler "like".

## Causes
1. The 0.6b ignores the prompt's "remove like when filler" rule. stripFillers ran on model output
   but only knew comma-bracketed and sentence-initial "Like,".
2. The stutter collapse lived only in ruleClean, never on model output
   (LLMCleanerRules.swift ruleClean; LLMCleaner.attempt returned stripFillers(result) only).
3. Comma-separated repeats ("like, like, like," / "I, I") were never collapsed anywhere.
4. Self-corrections on the <=8-word path never reach the model, and ruleClean had none.

## Fixes (both platforms; Swift LLMCleanerRules.swift, C# LLMCleanerRules.cs)
- `collapseRepeats`: space stutters ("the the") everywhere, comma stutters only for trip-words
  (like, I, we, the, it, ...) and only mid-sentence. Runs at the start and end of stripFillers, so
  model output gets it too. "Yep, yep." / "Hello, hello." / "really, really slow" stay.
- `stripBareLike`: only shapes with no real reading.
  - Sentence-initial "Like" + restart word (I, you're, we, why, make, please...), unless the next
    word makes "like" mean "as" (said, did, mentioned, know...). "Like I said" stays.
  - "and/but/or/so like" + the same restart words.
  - "is/was/it's/and... like" + really/actually/literally/...; after "to"/modals only
    actually/literally/basically/honestly/easily/... ("used to like really spicy food" stays).
- `applySelfCorrections`: "Tuesday, no, Wednesday" -> "Wednesday", closed classes only
  (weekdays, months minus "may", numbers/times). "no" needs its own comma ("one, no one else"
  stays). Off on the coding path (CLAUDE.md doctrine). `ruleClean(_, corrections:)` default false,
  so guards' word count and `--finish` are unchanged.
- Self-check: `checkDisfluencyRules` (Swift) / `DisfluencyRules` (C#), with negatives
  ("I like it", "It looks like rain", "Do it like this", "Like I said", "Try it and like it").

## Before/after (replaying shipped text through the new post-pass, `--finish`)
like-like 1->0, initial restart 7->0, like+adverb 3->0, stutters 9->0. 18 of 500 dictations
change; all 18 read by hand, no wrong deletion found. Bare "like" 81->77.

## Open
- Mid-sentence filler "like" (~70 remaining) is the bulk of the complaint and no safe regex
  separates it. Needs the model: try a polish few-shot demo with filler "like" mid-sentence, then
  bench it (CLAUDE.md: the last demo in a category is copied; place it carefully). Not done.
- Escalations: the 9-word "Oh yes, absolutely. Um I sent..." case is one where ruleClean output
  is already right; shipping rules instead of a 3 s escalation for short dictations (say <15 words)
  would cut that latency. Not measured, not done.
- `--clean` against the live 0.6b was mostly deadline misses during this session (other builds
  were competing for the GPU), so the model path was spot-checked once only.
- C# edits not compiled (no dotnet on this Mac).
