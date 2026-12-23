use crate::app_settings::{Cleanup, WritingStyle};
use crate::llm_cleaner_prompts::{dropping_trailing_period, lowercase_sentence_starts};
use crate::local_engine::ChatMessage;
use crate::text::{char_is_letter_or_digit, lower};

// Formal. ends a single line that ends in a letter or digit with a period. Casual drops the final
// period. very casual also starts sentences in lowercase.
pub fn apply_style(text: &str, style: WritingStyle, vocabulary: &[String]) -> String {
    match style {
        WritingStyle::Formal if text.ends_with(char_is_letter_or_digit) && !text.contains('\n') => format!("{text}."),
        WritingStyle::Formal => text.into(),
        WritingStyle::Casual => dropping_trailing_period(text).into(),
        WritingStyle::VeryCasual => dropping_trailing_period(&lowercase_sentence_starts(text, vocabulary)).into(),
    }
}

// Qwen3 is a hybrid reasoner and the runtime ignores reasoning_effort and
// chat_template_kwargs. Measured on qwen3-0.6b: without /no_think it burns ~1400 reasoning
// tokens and 8s per dictation; with it, 1 token and 0.2s. Last message only, so the cached
// prefix survives.
//
// On its OWN LINE, and that is not cosmetic: appended with a space it lands inside
// "Transcript: <words>", and the low-touch path copies every spoken word out. Measured over 15
// short terminal dictations: 10 of 15 wrong glued, 0 of 15 on its own line, same latency
// (134ms vs 141ms). Adding a coding demonstration does not fix it (9 of 15 still bad).
pub fn with_thinking_off(mut messages: Vec<ChatMessage>, model: &str) -> Vec<ChatMessage> {
    if let Some(last) = messages.last_mut().filter(|last| last.role == "user" && lower(model).contains("qwen3")) {
        last.content += "\n/no_think";
    }
    messages
}

// At or below this many spoken words the model never runs: it is measurably worse than the rules
// there, and the way it is worse is what users report as "it cuts off my words". Measured over 100 real
// dictations (45 of them this short) on qwen3-0.6b: model and rules agree on 33 of 45, and of
// the 12 disagreements the model loses content in 8 and improves 2. A skip rather than another
// guard because none can fire here — `looks_truncated`'s short branch allows a 50% drop above 3
// words, and `loses_content`/`drops_tail` are floored at 12 content words. Re-derive from
// history.json, not by feel.
pub const VERBATIM_WORDS: usize = 8;

// Cleanup's share of the latency budget; missing it ships `rule_clean`, so the budget is a guarantee
// rather than an average. It scales with the transcript because a flat one is wrong both ways:
// on qwen3-0.6b twelve words clean in 0.20s and 240 words in 1.51s, so a flat 450ms sent every
// long dictation to the rules path. Fast's base is 900ms and not 400 because real cleanup runs
// 280-729ms — a 400ms floor sat inside that spread and coin-flipped, four misses in five minutes
// by 14-47ms each. Accurate carries the same headroom over a model several times the size
// (qwen3-4b-2507 ~0.6s warm vs qwen3-0.6b ~0.2s), so both bases move together. The caps are
// backstops for a pathological transcript, not tuned numbers. Measured on the Mac's MLX runtime:
// llama.cpp on CPU is slower, so re-measure before trusting the Windows figures.
pub fn deadline_ms(words: u64, careful: bool) -> u64 {
    if careful { 6000.min(2000 + 15 * words) } else { 2500.min(900 + 6 * words) }
}

// Fast, smallest first. qwen3-0.6b (bench/results.md): 0.38s median, 0/25 over budget, paid for
// by rewording long agent-prompt cases often enough that the low-touch guard fires.
const SMALL_FAMILIES: &[&str] = &["qwen3-0.6b", "qwen3-1.7b", "llama-3.2-1b", "gemma-3-1b"];

// Accurate, and Fast's fallback when the machine has no small model. qwen3-4b-2507 ≈ 0.6s warm
// and matches gpt-oss-20b (~2-3s) on quality, so it leads. Every size that matters is named
// BEFORE the family containing it: a generic "qwen" matches the 0.6b, which silently collapses
// Accurate onto Fast.
const CAREFUL_FAMILIES: &[&str] =
    &["qwen3-4b-2507", "qwen3-4b", "gpt-oss", "ministral", "qwen3-1.7b", "qwen", "llama", "mistral", "gemma"];

// The model a mode runs on, of those installed. With the deadline, this is the whole mechanical
// content of Fast vs Accurate.
pub fn pick<'a>(ids: &[&'a str], mode: Cleanup) -> Option<&'a str> {
    // Reasoning variants burn seconds thinking before every dictation. Small models stay
    // eligible — `looks_truncated` catches the ones that summarize instead of cleaning.
    let unfit = ["embed", "whisper", "thinking", "reason", "-r1"];
    let chat: Vec<(&str, String)> =
        ids.iter().map(|&id| (id, lower(id))).filter(|(_, name)| !unfit.iter().any(|word| name.contains(word))).collect();
    let small = if mode == Cleanup::Fast { SMALL_FAMILIES } else { &[] };
    small
        .iter()
        .chain(CAREFUL_FAMILIES)
        .find_map(|family| chat.iter().find(|(_, name)| name.contains(family)))
        .or(chat.first())
        .map(|(id, _)| *id)
}
