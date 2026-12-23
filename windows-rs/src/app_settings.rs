use std::collections::HashSet;
use std::path::PathBuf;

use indexmap::IndexMap;
use serde::Deserialize;

use crate::text::lower;

// The only thing the user gets to say about cleanup: how much of the pause after they let go it may
// spend. Which model runs is something the app works out.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Cleanup {
    Fast,
    Accurate,
}

// How a dictation is written at the cursor. Formal. is capitals and full punctuation; Casual drops the
// final period; very casual also starts sentences in lowercase.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum WritingStyle {
    Formal,
    Casual,
    VeryCasual,
}

impl WritingStyle {
    pub fn label(self) -> &'static str {
        match self {
            Self::Formal => "Formal.",
            Self::Casual => "Casual",
            Self::VeryCasual => "very casual",
        }
    }
}

// Where the text is going. Each has its own style.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum StyleContext {
    Messages,
    Email,
    Other,
}

// What the text rules read from %APPDATA%\BisprBlow\settings.json. The app reads and writes the rest
// of that file from step 4 of the rewrite on.
#[derive(Default, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
pub struct AppSettings {
    dictionary: Vec<String>,
    // What a dictionary term gets misheard as, keyed by the term lowercased. Typed on the Dictionary
    // page; the respeller treats each as that term even when it is a real English word.
    pub heard_as: IndexMap<String, Vec<String>>,
    team_members: Vec<TeamMember>,
    // Display names from the cloud team roster. Kept apart from the team members so a sync never
    // rewrites the hand-typed list, and stored so the names still count before the roster loads.
    roster_names: Vec<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase")]
struct TeamMember {
    name: String,
}

// Built-in terms, merged under the user's dictionary and never shown.
pub const BUILT_IN_WORDS: [&str; 8] = ["Bispr Blow", "BisprBlow", "Claude", "Anthropic", "ChatGPT", "OpenAI", "GitHub", "Supabase"];

impl AppSettings {
    pub fn load() -> Self {
        let path = PathBuf::from(std::env::var_os("APPDATA").unwrap_or_default()).join(r"BisprBlow\settings.json");
        let text = match std::fs::read(path) {
            Ok(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Self::default(),
            Err(e) => {
                eprintln!("settings load failed: {e}");
                return Self::default();
            }
        };
        serde_json::from_str(text.trim_start_matches('\u{feff}')).unwrap_or_else(|e| {
            eprintln!("settings load failed: {e}");
            Self::default()
        })
    }

    // Terms cleanup corrects toward: dictionary, team names, roster, built-ins, trimmed and unique
    // ignoring case. The first spelling wins, so the user's casing does.
    pub fn vocabulary(&self) -> Vec<String> {
        let typed = self.dictionary.iter().chain(self.team_members.iter().map(|member| &member.name)).chain(&self.roster_names);
        let mut seen = HashSet::new();
        typed
            .map(String::as_str)
            .chain(BUILT_IN_WORDS)
            .map(str::trim)
            .filter(|term| !term.is_empty() && seen.insert(lower(term)))
            .map(str::to_owned)
            .collect()
    }
}

// The style that keeps what the two old switches gave. Both off was the default, not a choice, so it
// carries nothing.
pub fn migrated_style(lowercase: bool, period: bool) -> Option<WritingStyle> {
    if lowercase { Some(WritingStyle::VeryCasual) } else { period.then_some(WritingStyle::Formal) }
}
