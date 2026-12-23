use std::io::{BufRead, Write};
use std::process::ExitCode;

use anyhow::Result;
use bisprblow::app_settings::AppSettings;
use bisprblow::llm_cleaner_guards::{REWORDED, allowed_terms, rejection};
use bisprblow::llm_cleaner_prompts::{sanitize, static_prefix};
use bisprblow::llm_cleaner_rules::{RepeatMode, rule_clean, strip_fillers};
use bisprblow::llm_cleaner_vocabulary::apply_vocabulary;
use bisprblow::self_check;
use serde::Deserialize;
use serde_json::json;

// The same command-line seams the Mac binary has, so each piece can be driven and measured without
// the keyboard.
fn main() -> Result<ExitCode> {
    let settings = AppSettings::load();
    let flag = std::env::args().nth(1).unwrap_or_default();
    match flag.as_str() {
        "--self-check" => return Ok(ExitCode::from(self_check::run().min(255) as u8)),

        // bench/bench.py reads the real prompts from here so they can never drift from the app.
        "--print-prompt" => {
            let vocabulary = settings.vocabulary();
            let prompts = json!({ "default": static_prefix(&vocabulary, false), "lowTouch": static_prefix(&vocabulary, true) });
            print(&format!("{prompts:#}"));
        }

        // The dictionary respeller alone, against the real dictionary, one line of stdin per case.
        "--vocab" => {
            let vocabulary = settings.vocabulary();
            let mut out = std::io::stdout().lock();
            for line in std::io::stdin().lock().split(b'\n') {
                let line = String::from_utf8(line?)?;
                let line = line.trim_start_matches('\u{feff}').trim_end_matches('\r');
                writeln!(out, "{}", apply_vocabulary(line, &vocabulary, &settings.heard_as))?;
            }
        }

        // Everything cleanup does to a model's reply after the call, so the bench scores the text
        // that would land at the cursor. stdin {"raw","cleaned","lowTouch"?,"draftTerms"?}.
        "--finish" => {
            let input = std::io::read_to_string(std::io::stdin())?;
            let input = input.trim_start_matches('\u{feff}');
            let Finish { raw, cleaned, low_touch, draft_terms } = serde_json::from_str(if input.is_empty() { "{}" } else { input })?;
            let raw = raw.unwrap_or_default();
            let result = sanitize(&cleaned.unwrap_or_default(), &rule_clean(&raw, false));
            let allowed = allowed_terms(&settings.vocabulary(), &draft_terms.unwrap_or_default());
            let why = rejection(&result, &raw, low_touch.unwrap_or_default(), &allowed);
            let text = if why.is_some() { rule_clean(&raw, false) } else { strip_fillers(&result, RepeatMode::Cautious) };
            print(&json!({ "lossy": why.is_some(), "reworded": why == Some(REWORDED), "reason": why, "text": text }).to_string());
        }

        _ => {
            println!("unknown flag {flag}");
            return Ok(ExitCode::from(2));
        }
    }
    Ok(ExitCode::SUCCESS)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Finish {
    raw: Option<String>,
    cleaned: Option<String>,
    low_touch: Option<bool>,
    draft_terms: Option<Vec<String>>,
}

// Only ASCII leaves the program, so a console in any code page shows and pipes the same JSON.
fn print(json: &str) {
    let mut out = String::new();
    for c in json.chars() {
        if c.is_ascii() {
            out.push(c);
        } else {
            out.extend(c.encode_utf16(&mut [0; 2]).iter().map(|unit| format!("\\u{unit:04X}")));
        }
    }
    println!("{out}");
}
