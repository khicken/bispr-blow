use std::collections::HashSet;

use crate::context_detector::COMMON_WORDS;
use crate::llm_cleaner_rules::rule_clean;
use crate::text::{elements, is_letter, is_number, len, lower, re, replace};

fn word_count(text: &str) -> usize {
    text.split_whitespace().count()
}

// True when cleanup clearly lost content: it elided part of the transcript, or came back far
// shorter. An ellipsis anywhere counts: `transcriber::without_pause_marks` strips the recognizer's at
// the source, so one here is the model eliding. Length is judged against
// the transcript with fillers ALREADY removed: judging against the raw count builds in a bias as
// large as the filler share, so "um um so uh uh i think we should just ship it um today and see
// what breaks", correctly cleaned to nine words, was rejected because 55% of the raw 18 is 10.
pub fn looks_truncated(cleaned: &str, raw: &str) -> bool {
    let elides = |text: &str| text.contains("...") || text.contains('…');
    if elides(cleaned) && !elides(raw) {
        return true;
    }
    let raw_words = word_count(raw);
    let cleaned_words = word_count(cleaned);
    // Far longer than the transcript is not a cleanup: a leaked reasoning trace, or the model
    // answering the dictation instead of tidying it.
    if raw_words >= 5 && cleaned_words > raw_words * 5 / 2 {
        return true;
    }
    let spoken_words = word_count(&rule_clean(raw, false));
    if spoken_words < 12 {
        // Short dictations legitimately vary, so the floor is half rather than 0.55 — but not
        // unguarded: "Blue Jays, Blue Jays, Blue Jays" came back as "blue Jays.", six words to two.
        return spoken_words >= 3 && cleaned_words < spoken_words.div_ceil(2);
    }
    cleaned_words < (spoken_words as f64 * 0.55) as usize
}

// Content-word recall: did the words carrying the meaning survive? Counting words is not enough —
// a 45-word dictation came back at 24 with its whole second half deleted and PASSED, because 24
// clears 55% of the filler-stripped 40. Which half the survivors came from is what matters.
//
// Complements the others: `looks_truncated` catches gross length collapse, `rewords_content` catches a
// swap on the coding path, and this catches deletion on both paths. Function words are excluded
// via the recognizer's own list, so "we should probably" → "we should" is free.
//
// 0.8, and the margin is thinner than it looks: distinct words are counted, so the dictation above
// lost 53% of its text but only 25% of its content vocabulary, scoring exactly 0.75. Measured
// recall across bench/cases.json is 94-96%, so 0.8 keeps ~14 points of clearance.
const CONTENT_RECALL_FLOOR: f64 = 0.8;

pub fn loses_content(cleaned: &str, raw: &str) -> bool {
    let spoken: HashSet<String> = content_words(raw).into_iter().collect();
    // Below this a single dropped word swings the ratio too far to judge anything.
    if spoken.len() < 12 {
        return false;
    }
    let kept = content_words(cleaned).into_iter().collect::<HashSet<_>>().intersection(&spoken).count();
    (kept as f64) < spoken.len() as f64 * CONTENT_RECALL_FLOOR
}

// Did the last thing the speaker said survive? Both ratios above are structurally blind to
// "stopped early": a dictation ending "It should be really easy to do that." came back without
// that sentence at 50 words of 57 — 88% against a 55% floor and ~90% content recall against 0.8.
// Position is what a ratio throws away.
//
// The very last content word, not the last few; on that case the dropped sentence contributes
// exactly one. Two looseners are load-bearing rather than defensive: the 12-word floor (on a short
// dictation the final word is as likely to be a discarded "yeah"), and substring rather than
// equality, since a respelling or a plural fix is not a deletion.
//
// Measured over bench/cases.json, both models, 3 reps: fires on 0 of 27 real outputs while catching
// the repro and 2 of 5 multi-sentence cases with their last sentence deleted. It misses
// `snap_regions` — its final word is "picked" and the transcript said "pick" — and that trade is
// deliberate: a rejection ships `rule_clean`, so the false-positive rate is what decides this guard.
pub fn drops_tail(cleaned: &str, raw: &str) -> bool {
    let spoken = content_words(raw);
    let Some(last) = spoken.last().filter(|_| spoken.len() >= 12) else { return false };
    // Position, not presence: searching all of `cleaned` lets an earlier occurrence satisfy it,
    // which is how a 157-word dictation silently lost its closing "...then that's for the cleanup
    // too" — "cleanup" also appeared 90 words earlier, at index 38 of 128. Requiring the match in
    // the last quarter is what makes "compressed the middle" distinguishable from "gave up".
    let output = tokens(cleaned);
    let tail = &output[output.len().saturating_sub((output.len() / 4).max(8))..];
    // Prefix is for morphology, not a shorter unrelated word: "region" for "regions" is the same
    // word, "clean" for "cleanup" is not — the second half of that same miss, whose surviving tail
    // ended "should clean that up". One character of slack covers plural and possessive.
    !tail.iter().any(|t| {
        t.contains(last.as_str()) || (len(t) >= 4 && last.starts_with(t.as_str()) && len(last) <= len(t) + 1)
    })
}

// Did a whole sentence go? The guards above judge the dictation as one bag of words and are
// floored at 12 content words, so one lost sentence in sixty words clears all of them. A sentence
// is gone when under half of its content words survive; two is enough to judge, because
// `COMMON_WORDS` is broad and "bypass permissions" is all "I have bypass permissions on." has.
pub fn drops_sentence(cleaned: &str, raw: &str) -> bool {
    let output = tokens(cleaned);
    replace(re!(r"(?<=[.!?])\s+"), raw, "\n").split('\n').any(|sentence| {
        let content = content_words(sentence);
        // Substring, as in `drops_tail`: a respelling or a plural fix is not a deletion.
        let kept = content.iter().filter(|word| output.iter().any(|t| t.contains(word.as_str()))).count();
        content.len() >= 2 && kept * 2 < content.len()
    })
}

// Did the model write something else? The guards above look for lost words, so a ten-word question
// that came back as a different sentence passed them all. It catches a replacement, not an addition.
// Over 245 real cleanups the two that did this scored 0.57 and the next highest 0.26. Digits are
// exempt because they render spoken numbers.
pub fn invents_content(cleaned: &str, raw: &str) -> bool {
    let spoken = tokens(raw).concat();
    let output = tokens(cleaned);
    let unspoken = output.iter().filter(|t| !is_number(t) && !spoken.contains(t.as_str())).count();
    unspoken as f64 > output.len() as f64 * 0.4
}

fn tokens(text: &str) -> Vec<String> {
    let text = lower(text);
    let mut tokens = Vec::new();
    let mut word = String::new();
    for element in elements(&text) {
        if is_letter(element) || is_number(element) {
            word += element;
        } else if !word.is_empty() {
            tokens.push(std::mem::take(&mut word));
        }
    }
    if !word.is_empty() {
        tokens.push(word);
    }
    tokens
}

fn content_words(text: &str) -> Vec<String> {
    tokens(text).into_iter().filter(|t| len(t) >= 3 && !COMMON_WORDS.contains(t.as_str())).collect()
}

// Every guard in one place — they had already drifted: `--finish`, the seam bench.py scores
// through, never ran `loses_content`, so that guard's false-positive rate had never been measured
// on the set that exists to measure it. The strings are what the log and `--finish` print.
const TRUNCATED: &str = "dropped content";
const LOST_CONTENT: &str = "lost content words";
const DROPPED_TAIL: &str = "dropped the last thing said";
pub const DROPPED_SENTENCE: &str = "dropped a whole sentence";
pub const INVENTED: &str = "wrote words that were not said";
pub const REWORDED: &str = "reworded content on the coding path";

// None when `cleaned` is accepted, otherwise one of the reasons above.
pub fn rejection(cleaned: &str, raw: &str, low_touch: bool, allowed: &HashSet<String>) -> Option<&'static str> {
    // Small models summarize long dictations or stop mid-sentence. Losing the speaker's words is
    // worse than leaving fillers in.
    if looks_truncated(cleaned, raw) {
        Some(TRUNCATED)
    // Both paths: the meaning-carrying words have to still be there, even at an acceptable count.
    } else if loses_content(cleaned, raw) {
        Some(LOST_CONTENT)
    // And the one that catches it stopping at the very end, where neither ratio can see it.
    } else if drops_tail(cleaned, raw) {
        Some(DROPPED_TAIL)
    } else if drops_sentence(cleaned, raw) {
        Some(DROPPED_SENTENCE)
    } else if invents_content(cleaned, raw) {
        Some(INVENTED)
    // Low touch promised delete/repunctuate/respell only. Check it: a swap leaves the length alone.
    } else if low_touch && rewords_content(cleaned, raw, allowed) {
        Some(REWORDED)
    } else {
        None
    }
}

// The low-touch invariant, checked instead of trusted: every output word is traceable to the
// transcript in spoken order, or to the closed set the user gave us (dictionary + on-screen
// words), which is where "work tree" → "worktree" comes from.
//
// Catches rewording — a swapped word, an invented connective, a reordering — and is deliberately
// blind to deletion and capitalization, so it complements `looks_truncated` rather than replacing
// it. Two exemptions, or it fires on ordinary output: a token starting with a digit ("200",
// "500s") is a rendering of spoken number words, and two spoken words written as one ("back off"
// → "backoff") is a deleted space.
pub fn rewords_content(cleaned: &str, raw: &str, allowed: &HashSet<String>) -> bool {
    let source = tokens(raw);
    let mut rest = source.as_slice(); // order matters: only ever scan forward
    for word in tokens(cleaned) {
        if is_number(&word) || allowed.contains(&word) {
            continue;
        }
        let used = if let Some(hit) = rest.iter().position(|s| *s == word) {
            hit + 1
        // "back off" → "backoff": the two words have to be adjacent, or a compound could be
        // assembled from two words at opposite ends of the transcript.
        } else if let Some(pair) = rest.windows(2).position(|pair| pair.concat() == word) {
            pair + 2
        // A digit going back to the word it was heard as — the mirror of the exemption above.
        } else if let Some(digit) = rest.iter().position(|s| digit_homophones(s).contains(&word.as_str())) {
            digit + 1
        } else {
            return true;
        };
        rest = &rest[used..];
    }
    false
}

// What each digit may be turned back into, and nothing else. The recognizer decides between
// "for", "fore" and "four" on sound alone and then formats the number: "Just keep the best 4 and
// afterwards text." A closed table rather than "any word may replace a digit", which would licence
// rewriting every number. Only 0-10: past ten the numeral is almost always what was meant.
fn digit_homophones(digit: &str) -> &'static [&'static str] {
    match digit {
        "0" => &["zero", "oh", "owe"],
        "1" => &["one", "won"],
        "2" => &["two", "to", "too"],
        "3" => &["three"],
        "4" => &["four", "for", "fore"],
        "5" => &["five"],
        "6" => &["six"],
        "7" => &["seven"],
        "8" => &["eight", "ate"],
        "9" => &["nine"],
        "10" => &["ten"],
        _ => &[],
    }
}

// Everything the recognizer was biased toward — the dictionary plus the words on screen —
// tokenized the way `rewords_content` does, so respelling to a term the user gave us is allowed
// and inventing one is not.
pub fn allowed_terms(vocabulary: &[String], draft_terms: &[String]) -> HashSet<String> {
    vocabulary.iter().chain(draft_terms).flat_map(|term| tokens(term)).collect()
}
