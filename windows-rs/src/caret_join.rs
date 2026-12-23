// Fits a dictation to the text already left of the caret, so a paragraph dictated in pieces reads as
// one: "the build passed" after "I checked and" goes in as " the build passed", not "The build passed".
// Every piece of cleanup sees only its own words and starts a sentence, so this has to run last.
// Mirror of Sources/BisprBlow/CaretJoin.swift.

use std::collections::HashSet;
use std::sync::LazyLock;

use crate::llm_cleaner_vocabulary::WORD_LIST;
use crate::text::{char_is_letter, char_is_letter_or_digit, char_is_upper, is_lower, lower, same_ignoring_case};

// `before` is the field's text left of the caret, None when it could not be read. None, or an
// empty field, changes nothing. `is_english` takes a lowercased word.
pub fn fit(text: &str, before: Option<&str>, vocabulary: &[String], is_english: impl Fn(&str) -> bool) -> String {
    let (Some(before), Some(opening)) = (before, text.chars().next()) else { return text.into() };
    let Some(previous) = before.chars().next_back() else { return text.into() };

    // Spaces and tabs only: a newline before the caret is a line start. Closing quotes and brackets
    // are looked past, so `."` still ends a sentence.
    let said = before.trim_end_matches([' ', '\t', '"', '\'', '”', '’', ')', ']']);
    let mid_sentence = !said.is_empty() && !said.ends_with(['.', '!', '?', '\n', '\r']);
    let output = if mid_sentence { lowercased_first_word(text, vocabulary, is_english) } else { text.into() };

    if needs_space_after(previous) && !",.!?;:)]}'’\"”".contains(opening) { format!(" {output}") } else { output }
}

// A space goes after a word, a number, sentence punctuation or a closing bracket or curly quote. Not
// after an opener or a joiner like ( [ { / @ # - _, a straight quote (open or close is unknown), or
// CJK text, which is written without spaces.
fn needs_space_after(previous: char) -> bool {
    ".,!?;:)]}”’".contains(previous)
        || char_is_letter_or_digit(previous)
            && !matches!(previous, '\u{3040}'..='\u{30FF}' | '\u{3400}'..='\u{4DBF}' | '\u{4E00}'..='\u{9FFF}'
                | '\u{AC00}'..='\u{D7AF}' | '\u{F900}'..='\u{FAFF}')
}

fn lowercased_first_word(text: &str, vocabulary: &[String], is_english: impl Fn(&str) -> bool) -> String {
    let end = text.find(|c| !char_is_letter(c) && c != '\'' && c != '’').unwrap_or(text.len());
    let word = &text[..end];
    let mut letters = word.chars();
    let keeps_capital = !letters.next().is_some_and(char_is_upper)
        // "I", "I'm", "I'll": the pronoun is always capital.
        || word == "I" || word.starts_with("I'") || word.starts_with("I’")
        // "API", "GitHub": a capital past the first letter is a name or an acronym.
        || letters.clone().any(char_is_upper)
        || vocabulary.iter().any(|term| term.split(' ').find(|part| !part.is_empty()).is_some_and(|head| same_ignoring_case(head, word)))
        || !is_english(&lower(word));
    if keeps_capital {
        return text.into();
    }
    let rest = letters.as_str().len() + text.len() - end;
    let (first, rest) = text.split_at(text.len() - rest);
    lower(first) + rest
}

// Whether a lowercased word is ordinary English, from the list behind `ENGLISH_WORDS`.
// Not that set itself: it lowercases every entry, so "Sarah", "Paris" and "Monday", which the list
// only spells with a capital, would pass and lose theirs. Missing list: nothing passes, so every
// capital stays.
pub fn is_english(word: &str) -> bool {
    LOWERCASE_WORDS.contains(word.split(['\'', '’']).next().unwrap_or_default())
}

pub static LOWERCASE_WORDS: LazyLock<HashSet<&str>> =
    LazyLock::new(|| WORD_LIST.lines().map(str::trim).filter(|word| is_lower(word)).collect());
