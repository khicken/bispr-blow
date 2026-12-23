use std::sync::LazyLock;

use fancy_regex::{Captures, Regex};

use crate::text::{elements, is_letter, is_lower, lower, re, regex, replace, upper};

// ---- Deterministic filler removal

// Removes the fillers a regex gets right every time. Runs on the model's output too: measured on
// qwen3-0.6b, the model leaves "uh" and discourse "like" in about as often as it strips them.
//
// Two tiers, because the cost of a mistake is asymmetric. "um" and friends are never words, and
// neither are "oh", "hm", "hmm". "like" and "you know" are, so those are only touched in the
// shapes a real use never takes.
const HARD_FILLERS: &str = "um|umm|ummm|uh|uhh|uhhh|er|erm|ah|oh|hm|hmm";
// Words a comma after a filler follows. In history.json, a comma there almost always punctuated
// only the filler ("for, um, red"); "sign in, uh, then" loses a real one, and keeps its words.
const MID_CLAUSE_WORDS: &str = "the|a|an|for|on|of|to|in|at|with|from|and|but|or|because|if|our|your|my|their|his|her|its|is|are|was|be|very";

// How much of a stutter `strip_fillers` takes out. The rule path trusts that nobody repeats a word
// on purpose; a model's output was already cleaned, so a repeat left in it is more likely real
// ("I had had enough"), and on the coding path repeats can be identifiers or commands.
#[derive(Clone, Copy, PartialEq)]
pub enum RepeatMode {
    All,
    Cautious,
    Off,
}

pub fn strip_fillers(text: &str, repeats: RepeatMode) -> String {
    // Stutters first too, so a model's "like like," collapses before the comma-bracketed pass.
    let mut text = collapse_repeats(text, repeats);
    // A filler standing as its own sentence takes its full stop with it, or "Oh. Uh. the login
    // flow" comes out "Oh.. the login flow". Looped: one call rewrites each match once and a
    // consumed separator stops the next match starting, and these arrive in runs.
    text = until_settled(re!(format!(r"(?i)(^|[.!?]\s+|\x01)(?:{HARD_FILLERS})\s*[.!?]+\s*")), text, "$1\x01");
    // Opening a sentence, comma or no comma. The next word takes the capital the filler held.
    text = replace(re!(format!(r"(?i)(^|[.!?]\s+|\x01)(?:{HARD_FILLERS}),?\s+")), &text, "$1\x01");
    // A filler carries off the comma punctuating it, or removing the word strands it against the
    // previous one ("Update the uh, this cookbook, Doc." → "Update the, this cookbook, Doc.") —
    // and a dictation at or under `VERBATIM_WORDS` gets no model pass to tidy it. One pass, not
    // two: the leading `[\s\x01]` also matches the space inside ", um,", so a comma-bracketed
    // filler collapses to a single comma. That comma is right after "Basically" and wrong after
    // "is" ("is, um, standard"), so after a word in `MID_CLAUSE_WORDS` both commas go first.
    text = replace(re!(format!(r"(?i)\b({MID_CLAUSE_WORDS})\s*,\s*(?:{HARD_FILLERS})\s*,\s*")), &text, "$1 ");
    text = replace(re!(format!(r"(?i)(^|[\s\x01])(?:{HARD_FILLERS})\s*,\s*")), &text, "$1");
    // Anywhere else, one filler at a time: each match eats the separator the next would need.
    // `(^|[\s,\x01])` keeps "umbrella" and "uh-huh" intact, and counts a marker left above as a word
    // boundary so "um uh the tests" loses both fillers.
    static ANYWHERE: LazyLock<Vec<Regex>> = LazyLock::new(|| {
        HARD_FILLERS.split('|').map(|filler| regex(&format!(r"(?i)(^|[\s,\x01]){filler}([\s,.!?]|$)"))).collect()
    });
    for filler in ANYWHERE.iter() {
        text = replace(filler, &text, "$1$2");
    }
    static HEDGES: LazyLock<Vec<[Regex; 2]>> = LazyLock::new(|| {
        ["like", "you know"]
            .map(|hedge| [format!(r"(?i),\s*{hedge}\s*,\s*"), format!(r"(?i),\s*{hedge}\s*([.!?]|$)")].map(|p| regex(&p)))
            .into()
    });
    for [bracketed, trailing] in HEDGES.iter() {
        // Bracketed by commas: "it was, like, really slow". A real "like" is never bracketed.
        // Replaced by a space — the commas were only there for the hedge.
        text = replace(bracketed, &text, " ");
        // Trailing: "it's too slow, you know."
        text = replace(trailing, &text, "$1");
    }
    // Opening a sentence: "Too high. Like, way too high." \x01 marks where the capital goes;
    // a transcript never contains one.
    text = replace(re!(r"(?i)(^|[.!?]\s+)(?:like|you know),\s*"), &text, "$1\x01");
    text = strip_bare_like(&text);
    while let Some(mark) = text.find('\x01') {
        let rest = &text[mark + 1..];
        text = format!("{}{}", &text[..mark], capitalized(rest));
    }
    // Removing a filler can leave a stutter behind ("like um like" → "like like").
    tidy(&collapse_repeats(&text, repeats))
}

fn until_settled(pattern: &Regex, mut text: String, with: &str) -> String {
    loop {
        let next = replace(pattern, &text, with);
        if next == text {
            return text;
        }
        text = next;
    }
}

fn capitalized(text: &str) -> String {
    let head = elements(text).next().unwrap_or_default();
    upper(head) + &text[head.len()..]
}

// Bare "like" with no comma, only in shapes where it cannot be the verb or a comparison. The rest
// ("it could be like closer to") stays with the prompt: a wrong guess eats "sounds like really
// bad news", "I like it", "do it like this". In history.json (500 dictations, 2026-12-10) the
// 0.6b left a filler "like" in 30+ model cleanups; these shapes are the ones with no real reading.
// Mirrors LLMCleanerRules.swift.
//
// What follows has to be a speaker restarting ("Like I understand", "Like why", "and like
// we're"), never a verb that turns "like" into "as" ("Like I said", "like we did last time").
const LIKE_RESTART: &str = "(?:i|i'm|you|you're|we|we're|they|they're|he|she|it's|there's|that's\
    |why|please|maybe|make|just|literally|actually|honestly|basically|currently)";
const LIKE_AS_VERBS: &str = "(?:said|say|says|mentioned|discussed|talked|agreed|did|do|does|\
    had|have|planned|wanted|expected|thought|told|showed|asked|suggested|know)";
// An approximating adverb after "like" ("can like easily use", "is like really slow") is filler
// when the word before cannot make "like" the verb. After "to" or a modal it still can — "used
// to like really spicy food", "you can like really obscure bands" — so those hosts take only
// the adverbs that never modify an object.
const LIKE_COPULAS: &str = "(?:is|are|was|were|be|it's|that's|and|but|or|so|then|because)";
const LIKE_MODALS: &str = "(?:to|can|could|should|will|gonna|wanna|gotta)";
const LIKE_SENTENCE_ADVERBS: &str = "(?:actually|literally|basically|definitely|probably|honestly|easily|currently)";

fn strip_bare_like(text: &str) -> String {
    // Sentence-initial, and after a conjunction that opens a restart: "Like why can't we",
    // "and like we're not". `\x01` is the capital marker `strip_fillers` may have left.
    let restart = re!(format!(r"(?i)(^|[.!?]\s+|\x01)like\s+(?={LIKE_RESTART}\s+(?!{LIKE_AS_VERBS}\b)\w)"));
    let text = replace(restart, text, "$1\x01");
    let joined = re!(format!(r"(?i)\b(and|but|or|so)\s+like\s+(?={LIKE_RESTART}\s+(?!{LIKE_AS_VERBS}\b)\w)"));
    let text = replace(joined, &text, "$1 ");
    let copula = re!(format!(r"(?i)\b({LIKE_COPULAS})\s+like\s+(?=(?:{LIKE_SENTENCE_ADVERBS}|really|totally|super)\b)"));
    let text = replace(copula, &text, "$1 ");
    replace(re!(format!(r"(?i)\b({LIKE_MODALS})\s+like\s+(?={LIKE_SENTENCE_ADVERBS}\b)")), &text, "$1 ")
}

// A stutter: "the the", "I I", "simulation simulation". With commas between, only for words a
// speaker trips on rather than repeats for emphasis ("I, I think", "like, like, like"), and only
// mid-sentence, so "Yep, yep." and "really, really slow" are left alone.
//
// Cautious collapses only same-case repeats of words that are never doubled on purpose: "Will
// will" stays, and so do "had had", "that that", "really really", "no no" and the rest of
// REPEATABLE.
const REPEATABLE: &str = "had|that|is|really|very|so|no|yes|yeah|yep|bye|ha|haha|now|well|too|more|much|many|far|long|go";

fn collapse_repeats(text: &str, mode: RepeatMode) -> String {
    let (doubled, tripped) = match mode {
        RepeatMode::Off => return text.into(),
        RepeatMode::Cautious => (
            re!(format!(r"\b(?!(?i:{REPEATABLE})\b)([A-Za-z][\w']*)(\s+\1)+\b")),
            re!(r"\b(like|i|i'm|we|you|they|it|it's|the|a|to|and|but|my)(,\s+\1)+\b(?=,?\s+\w)"),
        ),
        RepeatMode::All => (
            re!(r"(?i)\b([a-z][\w']*)(\s+\1)+\b"),
            re!(r"(?i)\b(like|i|i'm|we|you|they|it|it's|the|a|to|and|but|so|is|my)(,\s+\1)+\b(?=,?\s+\w)"),
        ),
    };
    replace(tripped, &replace(doubled, text, "$1"), "$1")
}

// ---- Self-corrections

// "send it Tuesday, no, Wednesday" → "send it Wednesday". Only inside a closed class — weekdays,
// months, numbers, times — where both sides are plainly alternatives for one slot, so the swap
// cannot be a list ("X, or actually Y, or maybe Z" has no closed class). Never on the coding path:
// see CLAUDE.md, resolving a self-correction there is unrecoverable when it was really a list.
const CORRECTION_CLASSES: [&str; 3] = [
    "(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow|tonight)",
    // Not "may": it is a modal far more often than a month.
    "(?:january|february|march|april|june|july|august|september|october|november|december)",
    // Not right after a number word: in "thirty five, no, forty" the "five" is half of a number.
    concat!(
        r"(?<!\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|",
        r"sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|",
        r"hundred|thousand)[\s-])",
        r"(?:\d+(?::\d\d)?(?:\s?[ap]\.?m\.?)?|one|two|three|four|five|six|seven|eight|nine|ten|",
        "eleven|twelve|fifteen|twenty|thirty|forty|fifty|hundred|thousand)"
    ),
];
// "no" needs its own punctuation, or "one, no one else" would read as a correction.
const CORRECTION_MARKER: &str = r"(?:(?:no[,.]|(?:sorry|wait|actually|i mean|or rather)[,.]?)\s+){1,3}";

fn apply_self_corrections(text: &str) -> String {
    static PATTERNS: LazyLock<[Regex; 3]> = LazyLock::new(|| {
        CORRECTION_CLASSES.map(|slot| regex(&format!(r"(?i)\b{slot}[,.]?\s+{CORRECTION_MARKER}({slot})(?!\w)")))
    });
    PATTERNS.iter().fold(text.to_owned(), |text, pattern| until_settled(pattern, text, "$1"))
}

// Collapse leftover whitespace and dangling commas. The lookahead is load-bearing: punctuation is
// only pulled back onto the previous word when it ENDS something, or every leading-dot filename
// gets glued to the word before ("check the .env file" → "check the.env file").
fn tidy(text: &str) -> String {
    let text = replace(re!(r"\s{2,}"), text, " ");
    // A filler removed from between commas leaves both behind, and the pull-back below welds them
    // into ",,". Collapse here so any producer is covered.
    let text = replace(re!(r",(\s*,)+"), &text, ",");
    let text = replace(re!(r"\s+([,.!?])(?=\s|$)"), &text, "$1");
    text.trim_start_matches(|c: char| c == ',' || c.is_whitespace()).trim_end().into()
}

// ---- Spoken lists

// One family per list, so "first ... two ..." is not a sequence. Digits are there because the
// model writes "1." itself often enough.
const ORDINALS: [[&str; 10]; 3] = [
    ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"],
    ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"],
    ["1", "2", "3", "4", "5", "6", "7", "8", "9", "10"],
];

struct Marker {
    start: usize,
    end: usize,
    value: Option<usize>,
    opens_clause: bool,
    can_start: bool,
}

impl Marker {
    fn new(text: &str, family: &[&str], found: &Captures<str>) -> Option<Self> {
        let (whole, number) = (found.get(0)?, found.get(1)?);
        let value = family.iter().position(|word| *word == lower(number.as_str()));
        let opens_clause = re!(r"(?i)(?:^|[.!?:,]\s|\band\s)$").is_match(&text[..whole.start()]).unwrap_or(false);
        // Mid-clause, only a comma or colon marks a list: "this one is broken. Two, ..." is prose.
        let can_start = value == Some(0) && (opens_clause || text[number.end()..whole.end()].contains([',', ':']));
        Some(Self { start: whole.start(), end: whole.end(), value, opens_clause, can_start })
    }
}

// "One, X, two, Y, and three, Z" becomes a numbered list, one item per line. Why each condition
// exists, with the real dictation behind it, is in CLAUDE.md and `self_check_text`. The last item
// ends with its sentence, because nothing spoken marks where a list stops.
pub fn numbered_list(text: &str) -> String {
    static MARKERS: LazyLock<[Regex; 3]> = LazyLock::new(|| {
        ORDINALS.map(|words| regex(&format!(r"(?i)\b({})(?:\s*[,:.](?=\s)|\s+is\b)\s*", words.join("|"))))
    });
    if text.contains('\n') {
        return text.into();
    }
    for (family, pattern) in ORDINALS.iter().zip(MARKERS.iter()) {
        let markers: Vec<Marker> =
            pattern.captures_iter(text).flatten().filter_map(|found| Marker::new(text, family, &found)).collect();
        for (start, marker) in markers.iter().enumerate() {
            if !marker.can_start {
                continue;
            }
            let mut chain = vec![marker];
            for next in &markers[start + 1..] {
                // "the first one is the Canary ... so one, how do I test it? Two, ..." counts
                // from the "one" nearest the "two".
                if chain.len() == 1 && next.can_start {
                    chain = vec![next];
                } else if next.opens_clause {
                    if next.value != Some(chain.len()) {
                        break;
                    }
                    chain.push(next);
                }
            }
            if let Some(list) = list(text, &chain) {
                return list;
            }
        }
    }
    text.into()
}

fn list(text: &str, chain: &[&Marker]) -> Option<String> {
    let (last, earlier) = chain.split_last()?;
    if earlier.is_empty() {
        return None;
    }
    let mut items: Vec<&str> = chain.windows(2).map(|pair| &text[pair[0].end..pair[1].start]).collect();
    // The last item stops at its first sentence end; the rest is prose again.
    let rest = &text[last.end..];
    let end = re!(r"[.!?](?=\s|$)").find(rest).ok().flatten().map_or(rest.len(), |stop| stop.end());
    items.push(&rest[..end]);
    // A comma or "and" was only joining the items.
    let mut items: Vec<String> = items.iter().map(|item| replace(re!(r"(?i)(?:[\s,]+|\band\b)+$"), item, "")).collect();
    if !items.iter().all(|item| elements(item).any(is_letter)) {
        return None;
    }
    // "One is X, two is Y, and three is Z." should not end only its last item with a stop.
    let (last, earlier) = items.split_last_mut()?;
    if last.ends_with('.') && !earlier.iter().any(|item| item.ends_with(['.', '!', '?'])) {
        last.pop();
    }

    let mut intro = text[..chain[0].start].trim();
    intro = intro.strip_suffix(',').unwrap_or(intro);
    let mut out = intro.to_owned();
    if !intro.is_empty() {
        out += if intro.ends_with(['.', '!', '?', ':']) { "\n" } else { ":\n" };
    }
    let lines: Vec<String> = items.iter().enumerate().map(|(i, item)| format!("{}. {}", i + 1, capitalized(item))).collect();
    out += &lines.join("\n");
    let tail = rest[end..].trim();
    if !tail.is_empty() {
        out += "\n\n";
        out += &numbered_list(tail);
    }
    Some(out)
}

// ---- Rule-based fallback

// `corrections` is false on the coding path, where a resolved self-correction may really have
// been a list of options; see `apply_self_corrections`.
pub fn rule_clean(raw: &str, corrections: bool) -> String {
    let mut text = strip_fillers(raw, RepeatMode::All);
    if corrections {
        text = apply_self_corrections(&text);
    }
    if elements(&text).next().is_some_and(is_lower) { capitalized(&text) } else { text }
}
