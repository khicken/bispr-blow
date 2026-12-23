use std::collections::HashSet;
use std::sync::LazyLock;

use fancy_regex::NoExpand;
use indexmap::IndexMap;

use crate::caret_join::{self, LOWERCASE_WORDS};
use crate::correction_watcher::Correction;
use crate::text::{char_is_punctuation, char_is_upper, elements, is_letter, is_space, is_upper, len, lower, regex, replace, same_ignoring_case, utf16_len};

// Homophones the recognizer picks the wrong side of, keyed lowercase. The swap is
// unconditional, so "the coast of Maine" becomes "main" too. Keep it short.
const MISHEARD: &[(&str, &str)] = &[("maine", "main")];

// macOS reads its own /usr/share/dict/words; Windows has none, so windows/build.ps1 fetches the same
// list (FreeBSD's web2) and it ships in Resources beside the exe. Empty when the file is missing, which
// restores the old false positives rather than disabling respelling.
pub static WORD_LIST: LazyLock<String> = LazyLock::new(|| {
    let path = std::env::current_exe().unwrap_or_default().with_file_name("Resources").join("words.txt");
    match std::fs::read(&path) {
        Ok(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
        Err(e) => {
            eprintln!("vocabulary guard: Resources/words.txt unreadable ({e}), respelling unguarded");
            String::new()
        }
    }
});

// The gate `near` answers to: the word list, filtered to the lengths `near` can fire on.
pub static ENGLISH_WORDS: LazyLock<HashSet<&str>> = LazyLock::new(|| {
    static LOWERED: LazyLock<String> = LazyLock::new(|| lower(&WORD_LIST));
    LOWERED.lines().map(str::trim).filter(|word| len(word) >= 4).collect()
});

const INFLECTIONS: &[(&str, &[&str])] = &[
    ("ing", &["", "e"]), ("ed", &["", "e"]), ("ied", &["y"]), ("ies", &["y"]), ("es", &[""]), ("s", &[""]),
    ("'s", &[""]), ("ers", &["", "e"]), ("er", &["", "e"]), ("ly", &[""]),
];

// The word list is web2, which has "manage" but not "managing" or "managed". So a word is also
// English when a suffix comes off to a listed word. The lowercase list adds the words under four
// letters, so a fix to "use the Infisical" does not teach "use" and "the". Takes a lowercased word.
// Not contractions: learning adds them, through `caret_join::is_english`.
fn is_english_word(word: &str) -> bool {
    let listed = |word: &str| ENGLISH_WORDS.contains(word) || LOWERCASE_WORDS.contains(word);
    listed(word)
        || INFLECTIONS.iter().any(|(suffix, ends)| {
            let Some(stem) = word.strip_suffix(suffix) else { return false };
            let length = utf16_len(stem);
            // "running" → "run", "planned" → "plan".
            let mut letters = stem.chars();
            let doubled = length >= 3 && letters.next_back() == letters.clone().next_back();
            length >= 2 && (ends.iter().any(|end| listed(&format!("{stem}{end}"))) || doubled && listed(letters.as_str()))
        })
}

#[derive(Clone, Copy, PartialEq, PartialOrd)]
enum Tier {
    None,
    Near,
    Exact,
}

// A dictionary term with what matching it needs, worked out once per text rather than once per word.
struct Term<'a> {
    text: &'a str,
    lower: String,
    len: usize,
}

impl Term<'_> {
    // `word` is lowercased, `length` its letters.
    fn tier(&self, word: &str, length: usize, is_english: &LazyLock<bool, impl FnOnce() -> bool>) -> Tier {
        if word == self.lower {
            return Tier::Exact;
        }
        // An inflection of a term IS the term, heard correctly. "docs" is one edit from "doc" and is
        // not in the word list, so `near` respelled it, destroying the plural. Both directions, since
        // the dictionary may hold either form.
        let inflects = |a: &str, b: &str| matches!(a.strip_prefix(b), Some("s" | "es"));
        if length < 4 || self.len < 3 || inflects(word, &self.lower) || inflects(&self.lower, word) {
            return Tier::None;
        }
        // `near` fires on spelling alone, so it must never overwrite a word the recognizer got right:
        // levenshtein("code", "xcode") == 1 turned "code" into "Xcode". Across the shipped
        // dictionary "git" ate gift/gist/grit, "Vite" ate site/cite/bite, "Swift" ate shift,
        // "linter" ate liner/linger/linker, "Claude" ate clause.
        // Being real English is the discriminator, not being long: "Devy" → "Devi" is four letters
        // and is exactly what the dictionary is for.
        let edits = if length.max(self.len) >= 8 { 2 } else { 1 };
        if length.abs_diff(self.len) <= edits && !**is_english && levenshtein(word, &self.lower) <= edits {
            Tier::Near
        } else {
            Tier::None
        }
    }
}

fn bare(word: &str) -> &str {
    word.trim_matches(['"', '\'', ')', ']', '}', '”', '’', '(', '[', '{', '“', '‘', '.', ',', '!', '?', ';', ':'])
}

// Identifiers, paths, numbers: not the recognizer mishearing a name, leave them alone.
fn is_plain(word: &str) -> bool {
    !word.is_empty() && elements(word).all(is_letter) && !elements(word).skip(1).any(is_upper)
}

// Deterministic dictionary respelling, after the model, because at 0.6B-1.7B the model does not
// do it ("Robin Devy" shipped uncorrected with both names in the prompt) and the rules path
// has no model at all. Tiered, because a wrong swap corrupts the user's words:
//
// - exact: same letters, wrong case → take the dictionary casing ("claude" → "Claude").
// - near: edit distance ≤1 (≤2 from eight letters), four letters minimum — "Devy" → "Devi"
//   but never "def" → "dev".
// - joined: two words that concatenate into a term ("work tree" → "worktree").
//
// No sound-alike tier: one by phonetic key made 0 fixes over 500 real dictations and only ever
// rewrote the real words beside a `near` fix ("front end from Versel" → "frontend prod Vercel").
//
// The fourth tier, ahead of all three, is `MISHEARD`, for words the dictionary cannot express
// safely: "main" as an entry would make `near` rewrite "mail", "rain", "pain" and "gain" too.
// And ahead of that, heard-as: on the Mac the recognizer's rescorer takes those aliases from the
// audio, but Windows has no rescorer, so a word or phrase the user typed as a mishear of a term
// is that term here, even when it is a real English word.
pub fn apply_vocabulary(text: &str, vocabulary: &[String], heard_as: &IndexMap<String, Vec<String>>) -> String {
    let text = apply_heard_as(text, vocabulary, heard_as);
    let terms: Vec<Term> = vocabulary
        .iter()
        .filter(|term| !term.is_empty() && !term.contains(' '))
        .map(|term| Term { text: term, lower: lower(term), len: len(term) })
        .collect();

    // Each word and the space after it, so reassembly preserves the original spacing.
    let mut out = String::new();
    let mut words: Vec<(String, String)> = Vec::new();
    for element in elements(&text) {
        match words.last_mut() {
            None if is_space(element) => out += element,
            Some((_, space)) if is_space(element) => *space += element,
            Some((word, space)) if space.is_empty() => *word += element,
            _ => words.push((element.into(), String::new())),
        }
    }

    let mut words = words.into_iter().peekable();
    while let Some((mut word, mut space)) = words.next() {
        let plain = bare(&word);
        if is_plain(plain) {
            let spoken = lower(plain);
            let swap = |term: &str| word.replacen(plain, term, 1);
            // Two words that join into one term: "work tree" → "worktree".
            let joined = words.peek().filter(|_| word.ends_with(plain)).and_then(|(next, _)| {
                let second = bare(next);
                let both = lower(&format!("{plain}{second}"));
                let term = terms.iter().find(|term| is_plain(second) && term.lower == both)?;
                let tail: String = elements(next).skip(len(second)).collect();
                Some(swap(term.text) + &tail)
            });
            if let Some((_, fix)) = MISHEARD.iter().find(|(heard, _)| *heard == spoken) {
                word = swap(fix);
            } else if let Some(term) = joined {
                word = term;
                space = words.next().unwrap_or_default().1;
            } else {
                let is_english = LazyLock::new(|| is_english_word(&spoken));
                let length = len(&spoken);
                let mut best = (Tier::None, "");
                for term in &terms {
                    let tier = term.tier(&spoken, length, &is_english);
                    if tier > best.0 {
                        best = (tier, term.text);
                    }
                }
                let (tier, term) = best;
                if tier == Tier::Near || tier == Tier::Exact && term.chars().any(char_is_upper) {
                    word = swap(term);
                }
            }
        }
        out += &word;
        out += &space;
    }
    out
}

// A heard-as alias, word or phrase and any case, whole words only, is its term. Longest first, so
// "bisp for blow" wins over a shorter alias inside it. The term takes the dictionary's casing.
fn apply_heard_as(text: &str, vocabulary: &[String], heard_as: &IndexMap<String, Vec<String>>) -> String {
    let mut aliases: Vec<(&str, &str)> = heard_as
        .iter()
        .filter_map(|(key, aliases)| Some((aliases, vocabulary.iter().find(|term| same_ignoring_case(term, key))?)))
        .flat_map(|(aliases, term)| aliases.iter().map(move |alias| (alias.trim(), term.as_str())))
        .filter(|(alias, _)| !alias.is_empty())
        .collect();
    aliases.sort_by_key(|(alias, _)| std::cmp::Reverse(utf16_len(alias)));
    aliases.into_iter().fold(text.to_owned(), |text, (alias, term)| {
        let phrase = alias.split_whitespace().map(fancy_regex::escape).collect::<Vec<_>>().join(r"\s+");
        let pattern = regex(&format!(r"(?i)(?<![\p{{L}}\p{{N}}]){phrase}(?![\p{{L}}\p{{N}}])"));
        replace(&pattern, &text, NoExpand(term))
    })
}

// Soundex-style consonant classes, first letter included (so C and K agree), vowels reset the
// run. "christian" and "krishin" land one edit apart.
fn phonetic_key(word: &str) -> String {
    let mut key = String::new();
    let mut last = None;
    for letter in elements(word) {
        let code = match letter {
            "b" | "f" | "p" | "v" => '1',
            "c" | "g" | "j" | "k" | "q" | "s" | "x" | "z" => '2',
            "d" | "t" => '3',
            "l" => '4',
            "m" | "n" => '5',
            "r" => '6',
            "h" | "w" => continue,
            _ => {
                last = None;
                continue;
            }
        };
        if last != Some(code) {
            key.push(code);
        }
        last = Some(code);
    }
    key
}

fn is_word_like(text: &str) -> bool {
    elements(text).all(|c| is_letter(c) || c == "'" || c == "-")
}

// Whether a word the user retyped by hand is worth keeping in the dictionary. Same discriminator
// as the respeller: being real English. An entry for a real word licenses `near` on its
// neighbours, which is how "code" turned "just put a code fix for it" into "just put a Xcode Vite
// for it". BOTH words are tested against the word list — an edit away from real English is as
// likely to be a change of mind as a mishear — so the app learns only from what the recognizer
// plainly invented ("Devy", "kubernetis"). The pair also has to be a plausible mishear
// (`sounds_alike`).
pub fn learnable(misheard: &str, corrected: &str) -> bool {
    let (heard, fixed) = (lower(misheard), lower(corrected));
    heard != fixed
        && (3..=30).contains(&len(corrected))
        && is_word_like(corrected)
        && is_word_like(misheard)
        && is_new_word(&fixed)
        // Four letters is where `ENGLISH_WORDS` starts, so a shorter heard word is one the list
        // has no opinion about — and an opinion is the whole basis for learning here.
        && len(&heard) >= 4
        && !is_english_word(&heard)
        && sounds_alike(&heard, &fixed)
}

fn is_new_word(word: &str) -> bool {
    !is_english_word(word) && !caret_join::is_english(word)
}

// Same rough length, and either two edits apart or one apart in sound: a mishear, not a rewrite.
fn sounds_alike(heard: &str, fixed: &str) -> bool {
    len(heard).abs_diff(len(fixed)) <= 3
        && (levenshtein(heard, fixed) <= 2 || levenshtein(&phonetic_key(heard), &phonetic_key(fixed)) <= 1)
}

// The dictionary words a fix teaches. One word for one word is `learnable`'s call. A longer fix
// ("live kit" → "LiveKit", "Abhivit Pulapaka" → "Abhived Pulapaka") must pass the same shape test
// across the whole stretch, and teaches only the new words the word list has never heard of: a
// real word needs no teaching.
pub fn learned_words(fix: &Correction) -> Vec<String> {
    let words = |text: &str| -> Vec<String> { text.split(' ').filter(|word| !word.is_empty()).map(str::to_owned).collect() };
    let (heard, mut fixed) = (words(&fix.misheard), words(&fix.corrected));
    if heard.len() == 1 && fixed.len() == 1 {
        fixed.retain(|_| learnable(&fix.misheard, &fix.corrected));
        return fixed;
    }
    if !heard.iter().chain(&fixed).all(|word| is_word_like(word)) || !sounds_alike(&lower(&heard.concat()), &lower(&fixed.concat())) {
        return Vec::new();
    }
    let heard: HashSet<String> = heard.iter().map(|word| lower(word)).collect();
    fixed.retain(|word| len(word) >= 3 && is_new_word(&lower(word)) && !heard.contains(&lower(word)));
    fixed
}

// Keeps only the words that never put a word into one of `dictations` that was not already there,
// recasing included: those are text the user kept, so a word that changes one will do the same
// to the next. Repeats because dropping a word can hand its matches to another candidate.
pub fn harmless(mut kept: Vec<String>, vocabulary: &[String], dictations: &[String]) -> Vec<String> {
    loop {
        let with_kept = [vocabulary, &kept].concat();
        let mut blamed = HashSet::new();
        for line in dictations {
            let respelled = apply_vocabulary(line, &with_kept, &IndexMap::new());
            let said: HashSet<&str> = spoken_words(line).collect();
            blamed.extend(spoken_words(&respelled).filter(|word| !said.contains(word)).map(lower));
        }
        let before = kept.len();
        kept.retain(|word| !blamed.contains(&lower(word)));
        if kept.len() == before {
            return kept;
        }
    }
}

fn spoken_words(line: &str) -> impl Iterator<Item = &str> {
    line.split_whitespace().map(|word| word.trim_matches(char_is_punctuation))
}

fn levenshtein(a: &str, b: &str) -> usize {
    let b: Vec<&str> = elements(b).collect();
    let mut row: Vec<usize> = (0..=b.len()).collect();
    for (i, x) in elements(a).enumerate() {
        let mut previous = row[0];
        row[0] = i + 1;
        for (j, y) in b.iter().enumerate() {
            let cost = if x == *y { previous } else { previous.min(row[j]).min(row[j + 1]) + 1 };
            previous = row[j + 1];
            row[j + 1] = cost;
        }
    }
    row[b.len()]
}
