// Text as .NET sees it, for the rules ported from C#. Rust's own `to_lowercase` and `is_alphabetic`
// answer differently for some characters, and the two apps must not.

use fancy_regex::{Regex, RegexBuilder, Replacer};
use unicode_general_category::{GeneralCategory as G, get_general_category};
use unicode_segmentation::UnicodeSegmentation;

// What a reader sees as one character, so a decomposed "é" is one letter here as it is on the Mac.
pub fn elements(text: &str) -> impl DoubleEndedIterator<Item = &str> {
    text.graphemes(true)
}

pub fn len(text: &str) -> usize {
    elements(text).count()
}

// Of an element, its first code point decides.
fn first(element: &str) -> char {
    element.chars().next().unwrap_or_default()
}

pub fn is_letter(element: &str) -> bool {
    letter(first(element))
}

pub fn is_number(element: &str) -> bool {
    matches!(get_general_category(first(element)), G::DecimalNumber | G::LetterNumber | G::OtherNumber)
}

pub fn is_upper(element: &str) -> bool {
    get_general_category(first(element)) == G::UppercaseLetter
}

pub fn is_lower(element: &str) -> bool {
    get_general_category(first(element)) == G::LowercaseLetter
}

pub fn is_space(element: &str) -> bool {
    first(element).is_whitespace()
}

fn letter(c: char) -> bool {
    use G::{LowercaseLetter, ModifierLetter, OtherLetter, TitlecaseLetter, UppercaseLetter};
    matches!(get_general_category(c), UppercaseLetter | LowercaseLetter | TitlecaseLetter | ModifierLetter | OtherLetter)
}

// The `char_` tests are .NET's `char.IsX`, which sees half a character above U+FFFF and says no.
fn whole(c: char) -> bool {
    c <= '\u{FFFF}'
}

pub fn char_is_letter(c: char) -> bool {
    whole(c) && letter(c)
}

pub fn char_is_upper(c: char) -> bool {
    whole(c) && get_general_category(c) == G::UppercaseLetter
}

pub fn char_is_letter_or_digit(c: char) -> bool {
    char_is_letter(c) || whole(c) && get_general_category(c) == G::DecimalNumber
}

pub fn char_is_punctuation(c: char) -> bool {
    use G::{ClosePunctuation, ConnectorPunctuation, DashPunctuation, FinalPunctuation, InitialPunctuation, OpenPunctuation, OtherPunctuation};
    whole(c)
        && matches!(
            get_general_category(c),
            ConnectorPunctuation | DashPunctuation | OpenPunctuation | ClosePunctuation | InitialPunctuation | FinalPunctuation | OtherPunctuation
        )
}

// One character to one character: "ß" has no single capital, so it stays.
pub fn lower(text: &str) -> String {
    text.chars().map(|c| single(c, c.to_lowercase())).collect()
}

pub fn upper(text: &str) -> String {
    // Windows leaves the dotless i alone.
    text.chars().map(|c| if c == 'ı' { c } else { single(c, c.to_uppercase()) }).collect()
}

fn single(c: char, mut mapped: impl ExactSizeIterator<Item = char>) -> char {
    if mapped.len() == 1 { mapped.next().unwrap_or(c) } else { c }
}

pub fn same_ignoring_case(a: &str, b: &str) -> bool {
    upper(a) == upper(b)
}

pub fn utf16_len(text: &str) -> usize {
    text.encode_utf16().count()
}

// Without the limit, which .NET does not have either: past it a rule would panic on a long dictation.
pub fn regex(pattern: &str) -> Regex {
    RegexBuilder::new(pattern).backtrack_limit(usize::MAX).build().expect("a pattern that compiles")
}

pub fn replace(pattern: &Regex, text: &str, with: impl Replacer) -> String {
    pattern.replace_all(text, with).into_owned()
}

// A pattern compiled once, where it is used.
macro_rules! re {
    ($pattern:expr) => {{
        static PATTERN: std::sync::LazyLock<fancy_regex::Regex> = std::sync::LazyLock::new(|| $crate::text::regex(&$pattern));
        &*PATTERN
    }};
}
pub(crate) use re;
