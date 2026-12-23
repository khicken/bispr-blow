use crate::context_detector::PUNCTUATION;

// A correction the user made: what BisprBlow wrote, and what they replaced it with. Up to
// `LONGEST_FIX` words on either side.
pub struct Correction {
    pub misheard: String,
    pub corrected: String,
}

const LONGEST_FIX: usize = 3;

// The one stretch of up to `LONGEST_FIX` words that changed, or None. None for an insertion, a
// deletion, two edits around a kept word, a reflowed paragraph: those are the user writing, and there is
// no telling which half of a rewrite was a mishear. A wrong entry respells words that were
// already right. Words compare without their punctuation, which belongs to the sentence.
pub fn substitution(before: &str, after: &str) -> Option<Correction> {
    let old: Vec<&str> = before.split_whitespace().collect();
    let now: Vec<&str> = after.split_whitespace().collect();
    let same = |a: &str, b: &str| a.trim_matches(PUNCTUATION) == b.trim_matches(PUNCTUATION);
    let start = old.iter().zip(&now).take_while(|(a, b)| same(a, b)).count();
    let (old, now) = (&old[start..], &now[start..]);
    let kept = old.iter().rev().zip(now.iter().rev()).take_while(|(a, b)| same(a, b)).count();
    let (old, now) = (&old[..old.len() - kept], &now[..now.len() - kept]);
    if !(1..=LONGEST_FIX).contains(&old.len())
        || !(1..=LONGEST_FIX).contains(&now.len())
        || old.iter().any(|word| now.iter().any(|other| same(word, other)))
    {
        return None;
    }

    let trimmed = |words: &[&str]| words.join(" ").trim_matches(PUNCTUATION).to_owned();
    let (misheard, corrected) = (trimmed(old), trimmed(now));
    (!misheard.is_empty() && !corrected.is_empty()).then_some(Correction { misheard, corrected })
}
