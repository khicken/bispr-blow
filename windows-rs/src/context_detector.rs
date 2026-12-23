use std::collections::HashSet;
use std::sync::LazyLock;

use crate::app_settings::StyleContext;
use crate::text::{char_is_letter, char_is_upper, lower, utf16_len};

pub enum AppCategory {
    Messaging,
    Coding,
    Writing,
    Browser,
    General,
}

#[derive(Default)]
pub struct AppContext {
    // The process name ("Code", "WindowsTerminal", "chrome"), the nearest thing Windows has.
    pub bundle_id: String,
    pub app_name: String,
    pub window_title: String,
    // Text already sitting in the field being dictated into. Only its terms are used, through
    // `draft_terms`: the text itself must not reach the cleanup prompt.
    pub draft: String,
    // What the field calls itself — a placeholder, label or description ("Message #general"), often the
    // only thing a field exposes when empty, which is when the draft has nothing to give.
    pub field_label: String,
}

const MESSAGING: &[&str] = &["teams", "ms-teams", "discord", "slack", "whatsapp", "telegram", "signal", "messenger"];
const CODING: &[&str] = &[
    "windowsterminal", "powershell", "pwsh", "cmd", "conhost", "wt", "wezterm-gui", "alacritty", "warp", "mintty",
    "code", "code - insiders", "cursor", "windsurf", "devenv", "zed", "sublime_text", "notepad++",
    "idea64", "pycharm64", "webstorm64", "rider64", "clion64", "goland64", "phpstorm64", "rubymine64", "studio64",
];
const WRITING: &[&str] = &["outlook", "olk", "winword", "notion", "obsidian", "onenote", "thunderbird", "notepad"];
const EMAIL: &[&str] = &["outlook", "olk", "hxoutlook", "mail", "thunderbird"];
const BROWSERS: &[&str] = &["msedge", "chrome", "firefox", "brave", "arc", "dia", "opera", "vivaldi"];

impl AppContext {
    pub fn category(&self) -> AppCategory {
        let id = lower(&self.bundle_id);
        let title = lower(&self.window_title);
        let is_in = |apps: &[&str]| apps.contains(&id.as_str());
        if is_in(MESSAGING) {
            AppCategory::Messaging
        } else if is_in(CODING) || title.contains("claude code") || title.contains("claude") && id.contains("terminal") {
            AppCategory::Coding
        } else if is_in(WRITING) {
            AppCategory::Writing
        } else if is_in(BROWSERS) {
            AppCategory::Browser
        } else {
            AppCategory::General
        }
    }

    // Which of the three styles applies. Coding has none: its text is left as the cleanup returned it.
    pub fn place(&self) -> Option<StyleContext> {
        let id = lower(&self.bundle_id);
        let title = lower(&self.window_title);
        let mail_site = BROWSERS.contains(&id.as_str()) && (title.contains("gmail") || title.contains("outlook"));
        match self.category() {
            AppCategory::Coding => None,
            AppCategory::Messaging => Some(StyleContext::Messages),
            _ if mail_site || EMAIL.contains(&id.as_str()) => Some(StyleContext::Email),
            _ => Some(StyleContext::Other),
        }
    }

    // The words already on screen, handed to the recognizer as bias — the general mechanism behind
    // mishearing. The recognizer picks between near homophones on acoustics plus a general-English
    // model, which has no idea the user is looking at code ("query" → "quarry", "prod" → "proud"),
    // and the right word is usually already in the buffer.
    //
    // Identifiers lead, because they are what a bias list exists for. Plain words follow: in a code
    // buffer the plain lowercase words ARE the domain vocabulary, which a "distinctive shapes only"
    // filter threw away. Only words common in any English are dropped, and the list stays capped,
    // since a long one dilutes every entry.
    pub fn draft_terms(&self) -> Vec<String> {
        let mut seen = HashSet::new();
        let (mut identifiers, mut plain) = (Vec::new(), Vec::new());
        for token in self.field_label.split_whitespace().chain(self.draft.split_whitespace()) {
            let term = token.trim_matches(PUNCTUATION);
            let length = utf16_len(term);
            if !(3..=30).contains(&length) || !term.chars().any(char_is_letter) || !seen.insert(lower(term)) {
                continue;
            }
            if term.contains(['.', '_', '-']) || term.chars().skip(1).any(char_is_upper) {
                identifiers.push(term.to_owned());
            } else if length >= 4 && !COMMON_WORDS.contains(lower(term).as_str()) {
                plain.push(term.to_owned());
            }
        }
        identifiers.into_iter().chain(plain).take(TERM_CAP).collect()
    }
}

const TERM_CAP: usize = 50;

// Punctuation the recognizer or the user may have left around a word; the word itself is what
// goes in the dictionary.
pub const PUNCTUATION: [char; 14] = ['.', ',', ';', ':', '!', '?', '"', '\'', '(', ')', '[', ']', '{', '}'];

// Words common in every kind of English, so biasing toward them says nothing about the topic.
// Only function words and generic verbs: "cache", "query", "branch", "commit" are ordinary
// English AND domain terms, and dropping them would remove exactly the words this is for.
pub static COMMON_WORDS: LazyLock<HashSet<&str>> = LazyLock::new(|| {
    [
        "about", "after", "again", "against", "actually", "all", "also", "always", "and", "another",
        "any", "anything", "are", "around", "back", "because", "been", "before", "being", "both",
        "but", "came", "can", "come", "could", "did", "does", "doing", "done", "down", "each",
        "even", "ever", "every", "few", "first", "for", "from", "get", "gets", "getting", "give",
        "going", "gone", "good", "got", "had", "has", "have", "having", "her", "here", "him", "his",
        "how", "into", "its", "itself", "just", "keep", "kind", "know", "last", "least", "less",
        "let", "like", "little", "long", "look", "lot", "made", "make", "makes", "many", "may",
        "maybe", "might", "more", "most", "much", "must", "need", "never", "next", "not", "nothing",
        "now", "off", "once", "one", "only", "onto", "other", "our", "out", "over", "own", "part",
        "put", "quite", "rather", "really", "right", "said", "same", "say", "see", "seen", "shall",
        "she", "should", "since", "some", "something", "still", "such", "sure", "take", "than",
        "that", "the", "their", "them", "then", "there", "these", "they", "thing", "things",
        "think", "this", "those", "though", "through", "time", "too", "took", "two", "under",
        "until", "use", "used", "using", "very", "want", "was", "way", "well", "went", "were",
        "what", "when", "where", "whether", "which", "while", "who", "why", "will", "with",
        "without", "would", "yes", "yet", "you", "your",
    ]
    .into()
});
