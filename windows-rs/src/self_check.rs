use std::collections::HashSet;
use std::sync::atomic::{AtomicI32, Ordering};

use indexmap::IndexMap;

use crate::app_settings::{AppSettings, BUILT_IN_WORDS, Cleanup};
use crate::caret_join::{LOWERCASE_WORDS, fit, is_english};
use crate::context_detector::AppContext;
use crate::llm_cleaner::{VERBATIM_WORDS, deadline_ms, pick, with_thinking_off};
use crate::llm_cleaner_guards::{DROPPED_SENTENCE, INVENTED, drops_sentence, drops_tail, invents_content, looks_truncated, loses_content, rejection, rewords_content};
use crate::llm_cleaner_prompts::{FEW_SHOT, LOW_TOUCH_FEW_SHOT, dropping_trailing_period, sanitize, user_message};
use crate::llm_cleaner_rules::{RepeatMode::All, rule_clean, strip_fillers};
use crate::llm_cleaner_vocabulary::{ENGLISH_WORDS, apply_vocabulary};
use crate::local_engine::ChatMessage;
use crate::self_check_text;
use crate::transcriber::without_pause_marks;

// `BisprBlow --self-check`: asserts the text logic that silently loses user words if it breaks. Every
// failure is printed, and the exit code is the number of them.
pub static FAILURES: AtomicI32 = AtomicI32::new(0);

macro_rules! that {
    ($ok:expr) => { that!($ok, "{}", stringify!($ok)) };
    ($ok:expr, $($what:tt)+) => {
        if !$ok {
            crate::self_check::FAILURES.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            println!("FAIL {}:{}  {}", file!(), line!(), format_args!($($what)+));
        }
    };
}
pub(crate) use that;

macro_rules! equal {
    ($actual:expr, $expected:expr) => {{
        let (actual, expected) = (&$actual, &$expected);
        that!(*actual == *expected, "{}\n  got:      {actual:?}\n  expected: {expected:?}", stringify!($actual));
    }};
}
pub(crate) use equal;

pub fn run() -> i32 {
    run_text();
    self_check_text::run();
    check_caret_join();
    let failures = FAILURES.load(Ordering::Relaxed);
    if failures == 0 { println!("self-check passed") } else { println!("self-check FAILED ({failures})") }
    failures
}

pub fn strings(words: &[&str]) -> Vec<String> {
    words.iter().map(|word| word.to_string()).collect()
}

pub fn context(process: &str, app: &str, title: &str) -> AppContext {
    AppContext { bundle_id: process.into(), app_name: app.into(), window_title: title.into(), ..Default::default() }
}

// The transcript inside a demonstration's user message.
pub fn spoken(user: &str) -> &str {
    user.rsplit_once("Transcript: ").expect("a transcript line").1
}

// The text half: the guards, fillers, respeller and prompt plumbing, none of which need a model or
// a window. `self_check_text` holds the rest of the text checks.
fn run_text() {
    let no_terms = HashSet::new();
    let user = |content: &str| ChatMessage { role: "user".into(), content: content.into() };
    let raw = "okay so um i tested the new build and uh the login flow it's mostly working \
        but i found like two issues one is the spinner never goes away and two um when \
        you log out it doesn't clear the session so we should fix those before friday";

    // Trailing off, or coming back half-length, means content was dropped.
    that!(looks_truncated("We should update the prompt and tailor...", raw));
    that!(looks_truncated("I tested the new build and found two issues.", raw));
    // Elision mid-sentence, on a short dictation: "what's in this PR?" became "...".
    that!(looks_truncated(
        "Yeah, wait... Can you see the link again?",
        "Yeah, wait, what's in this PR? Can you see the link again?"));
    // An ellipsis the speaker actually dictated is not the model's doing.
    that!(!looks_truncated("Wait... never mind.", "wait ... never mind"));
    // A leaked reasoning trace, or the model answering instead of cleaning, runs long.
    that!(looks_truncated(
        "Okay, let me tackle this. The user is dictating in Slack and wants the transcript \
        cleaned. First I should check for filler words, then apply the style rules for \
        chat, then make sure the question is preserved rather than answered.",
        "yeah wait what's in this PR"));
    that!(!looks_truncated(
        "I tested the new build and the login flow is mostly working, but I found two issues. \
        First, the spinner never goes away. Second, when you log out it doesn't clear the \
        session. We should fix those before Friday.", raw));
    // Short dictations legitimately shrink a lot.
    that!(!looks_truncated("Does it work?", "um does it uh does it work"));
    // Filler-stuffed speech is measured against the transcript with the fillers already gone.
    let stuffed = "um um so uh uh i think we should just ship it um today and see what breaks";
    that!(!looks_truncated("We should ship it today and see what breaks.", stuffed));
    // A one-line summary of the same transcript still is.
    that!(looks_truncated("Ship it today.", stuffed));

    equal!(rule_clean("um the the tests uh pass", false), "The tests pass");
    // Stacked fillers: the per-filler pass eats the space it matched on.
    equal!(rule_clean("um um so uh uh we should just ship it", false), "So we should just ship it");

    // Fillers the model left in its own output.
    equal!(strip_fillers("It was, like, really slow.", All), "It was really slow.");
    equal!(strip_fillers("Too high. Like, way too high.", All), "Too high. Way too high.");
    equal!(strip_fillers("It ships Friday, you know.", All), "It ships Friday.");
    // ...and the same words in their real senses are never touched.
    equal!(strip_fillers("I like it, and it looks like a bug, something like that.", All),
                "I like it, and it looks like a bug, something like that.");
    equal!(strip_fillers("Do you know the answer?", All), "Do you know the answer?");
    equal!(strip_fillers("Ship it and like the post.", All), "Ship it and like the post.");

    // Dictionary respelling is code, not the model.
    let vocab = ["Rohin", "Devi", "Claude", "worktree", "Kubernetes"];
    let respelled = |text: &str, terms: &[&str]| apply_vocabulary(text, &strings(terms), &IndexMap::new());
    // One edit away respells; exact letters in the wrong case take the dictionary casing.
    equal!(respelled("Ask Devy about it.", &vocab), "Ask Devi about it.");
    equal!(respelled("ask claude to fix it", &vocab), "ask Claude to fix it");
    // Nothing respells by sound. "Robin" is a real word, so it stays even beside a fixed "Devy".
    equal!(respelled("My name is Robin Devy.", &vocab), "My name is Robin Devi.");
    let neighbours = ["Vercel", "frontend", "BisprBlow", "prod", "dev", "repo", "Claude", "worktree"];
    equal!(respelled("We move the front end from Versel.", &neighbours), "We move the frontend from Vercel.");
    equal!(respelled("Ask Claude to open the Bisperblo works tree.", &neighbours),
                "Ask Claude to open the BisprBlow works tree.");
    equal!(respelled("a token bucket per api key", &["Vite", "API", "git"]), "a token bucket per API key");
    // Not every robin is Rohin and not every cloud is Claude.
    equal!(respelled("a robin in the garden", &vocab), "a robin in the garden");
    equal!(respelled("push it to cloud storage", &vocab), "push it to cloud storage");
    // A word the recognizer got RIGHT is never respelled, however close it sits to a term.
    equal!(respelled("just put a code fix for it", &["Xcode", "Vite"]), "just put a code fix for it");
    equal!(respelled("i sent you a gift", &["git"]), "i sent you a gift");
    equal!(respelled("hold shift and click", &["Swift"]), "hold shift and click");
    let plain = "open the cloud doc, then blow it up and get the hub working";
    equal!(respelled(plain, &BUILT_IN_WORDS), plain);
    equal!(respelled("ask claude in github", &BUILT_IN_WORDS), "ask Claude in GitHub");
    // A join leaves its neighbours alone.
    equal!(respelled("Says North Wind for all six.", &["northwind", "git", "Vite"]), "Says northwind for all six.");
    equal!(respelled("not just say North Wind everywhere", &["northwind", "git", "Prettier"]),
                "not just say northwind everywhere");
    // An inflection of a term is the term: "docs" must not be respelled to "doc".
    equal!(respelled("can you run the docs page locally", &["doc", "dev", "Vite"]), "can you run the docs page locally");
    // The guard is the word list, so its absence must not be silent.
    that!(!ENGLISH_WORDS.is_empty(), "Resources/words.txt is missing: vocabulary respelling is unguarded");
    // Two words that concatenate into a term join.
    equal!(respelled("commit the work tree changes", &vocab), "commit the worktree changes");
    // Short words never respell, and identifiers are untouchable.
    equal!(respelled("def main", &["dev"]), "def main");
    equal!(respelled("run FLAG_RETRY_V2 now", &["flagRetry"]), "run FLAG_RETRY_V2 now");

    // Recognizer homophones, from the real transcript "...merged into Maine".
    equal!(respelled("merge it into Maine.", &[]), "merge it into main.");
    equal!(respelled("rebase onto Maine", &vocab), "rebase onto main");
    equal!(respelled("check the mail in the rain", &vocab), "check the mail in the rain");

    // Heard-as: Windows has no rescorer, so an alias the user typed is respelled here, a word or a
    // phrase, any case, whole words only, even when it is real English.
    let heard_as = IndexMap::from([
        ("Krishin".to_owned(), strings(&["Christian"])),
        ("BisprBlow".to_owned(), strings(&["bisp for blow"])),
    ]);
    let terms = strings(&["Krishin", "BisprBlow"]);
    equal!(apply_vocabulary("ask christian about it", &terms, &heard_as), "ask Krishin about it");
    equal!(apply_vocabulary("open Bisp For Blow now", &terms, &heard_as), "open BisprBlow now");
    equal!(apply_vocabulary("the christianity club", &terms, &heard_as), "the christianity club");
    equal!(apply_vocabulary("ask Christian", &terms, &IndexMap::new()), "ask Christian");

    // The words come out of settings.json in priority order, unique ignoring case, first spelling wins.
    let settings: AppSettings = serde_json::from_str(
        r#"{"Dictionary":["claude"," "],"TeamMembers":[{"Name":"Ada"},{"Name":"vite"}],"RosterNames":["ada","Bo","Vite"],"HeardAs":{"bo":["beau"]}}"#,
    ).unwrap();
    let merged = settings.vocabulary();
    equal!(merged[..4], ["claude", "Ada", "vite", "Bo"]);
    equal!(merged.len(), 4 + BUILT_IN_WORDS.len() - 1);
    equal!(apply_vocabulary("ask beau", &merged, &settings.heard_as), "ask Bo");

    // The trailing period comes off in the Casual styles, but only a lone final full stop.
    equal!(dropping_trailing_period("Blue Jays."), "Blue Jays");
    equal!(dropping_trailing_period("Did the deploy work?"), "Did the deploy work?");
    equal!(dropping_trailing_period("Ship it. Then tag it"), "Ship it. Then tag it");
    equal!(dropping_trailing_period("tail app.log"), "tail app.log");
    // Bare "like" mid-sentence is deliberately left in.
    equal!(strip_fillers("the system tray or like the task bar", All), "the system tray or like the task bar");

    // A leading-dot filename must survive the tidy pass.
    equal!(strip_fillers("check the .env file", All), "check the .env file");
    equal!(strip_fillers("cd ../src and run it", All), "cd ../src and run it");
    equal!(strip_fillers("open .gitignore and .env", All), "open .gitignore and .env");
    // ...while punctuation that really is terminal still gets pulled back.
    equal!(strip_fillers("It was really slow .", All), "It was really slow.");
    equal!(strip_fillers("Ship it , then commit", All), "Ship it, then commit");

    // Interjections, and the stray full stop they left behind.
    equal!(strip_fillers("Oh. Uh. The login flow is broken.", All), "The login flow is broken.");
    equal!(rule_clean("oh so i think we should ship it", false), "So i think we should ship it");
    equal!(strip_fillers("It's fine. Oh and also the spinner hangs.", All), "It's fine. And also the spinner hangs.");
    // Both fillers go, not just the first: the marker counts as a word boundary.
    equal!(rule_clean("um uh the tests pass", false), "The tests pass");
    // "oh" inside a word is not an interjection.
    equal!(strip_fillers("Ohio and Ahmed shipped it", All), "Ohio and Ahmed shipped it");
    // Deliberate phrase repetition collapsing on a short dictation trips the truncation guard.
    that!(looks_truncated("blue Jays.", "Blue Jays, Blue Jays, Blue Jays"));
    // ...while legitimate short cleanups still clear the floor.
    that!(!looks_truncated("Does it work?", "um does it uh does it work"));
    that!(!looks_truncated("at 3", "at 2 actually 3"));

    // A filler between commas takes one comma with it, not neither.
    equal!(strip_fillers("Basically, um, we want the script", All), "Basically, we want the script");
    equal!(strip_fillers("a smaller model decide, oh, this seems incoherent", All),
                "a smaller model decide, this seems incoherent");
    // After a word no clause ends on, neither comma was real.
    equal!(strip_fillers("the format is, um, standard", All), "the format is standard");
    equal!(strip_fillers("because, uh, it's slow", All), "because it's slow");
    // A filler that brought its own comma takes it along.
    equal!(strip_fillers("Update the uh, this cookbook, Doc.", All), "Update the this cookbook, Doc.");

    equal!(sanitize("```\nhello\n```", "x"), "hello");
    equal!(sanitize("", "fallback"), "fallback");
    equal!(sanitize("<think> Meet on Thursday.", "x"), "Meet on Thursday.");

    // No em dash reaches the cursor, spaced or not.
    equal!(sanitize("both — I don't know", ""), "both, I don't know");
    equal!(sanitize("both—I don't know", ""), "both, I don't know");
    that!(!LOW_TOUCH_FEW_SHOT.iter().any(|(_, cleaned)| cleaned.contains('—')));
    that!(!FEW_SHOT.iter().any(|(_, cleaned)| cleaned.contains('—')));

    // The recognizer marks a pause with an ellipsis; it is stripped at the source, which keeps
    // `looks_truncated`'s elision check armed.
    equal!(without_pause_marks("You check blue jet bottles again to see... If we already offloaded this work."),
                "You check blue jet bottles again to see If we already offloaded this work.");
    equal!(without_pause_marks("wait … never mind"), "wait never mind");
    equal!(without_pause_marks("so anyway..."), "so anyway");
    // Two dots are left alone: a spoken relative path is not a pause.
    equal!(without_pause_marks("cd ../src"), "cd ../src");
    that!(looks_truncated(
        "I tested the build and...",
        &without_pause_marks("i tested the build and uh the login flow was \
                                      mostly working... but the spinner never stopped")));

    // Verbatim from history: 45 words in, 24 out, the whole second half deleted, and it PASSED
    // `looks_truncated` because 24 clears 55% of the filler-stripped 40 by two words.
    let half_lost = "In the text section, we should also add a formatting option to like reduce \
        commas, like then, I don't know, or do like punctuation. So if it's on, it would be \
        like one of my punctuation. I I don't know, justice system problem or something.";
    let first_half_only = "In the text section, we should also add a formatting option to like \
        reduce commas, like then, I don't know, or do like punctuation.";
    that!(!looks_truncated(first_half_only, half_lost));
    that!(loses_content(first_half_only, half_lost));
    // A correct cleanup of the same transcript keeps the content and must not be rejected.
    that!(!loses_content(
        "In the text section, we should also add a formatting option to reduce commas, or adjust \
        punctuation. So if it's on, it would adjust my punctuation. I don't know, just a \
        system problem or something.", half_lost));
    // Filler-heavy speech compressed hard is not content loss.
    that!(!loses_content(
        "I tested the new build and the login flow is mostly working, but I found two issues. \
        First, the spinner never goes away. Second, when you log out it doesn't clear the \
        session. We should fix those before Friday.", raw));
    // Too short to judge.
    that!(!loses_content("Does it work?", "um does it uh does it work"));

    // Verbatim, and it reproduced every run: the last sentence simply gone, at 88% of the words
    // and ~90% content recall, so both ratios pass it. Position is what sees it.
    let tail_lost = "Date filtering is very limited, and there is some redundant types at the \
        bottom. The custom line should be a, should show a modal that will show, like, a date \
        selection and time selection. So not only it'll be days, but also time. Like, let's \
        say I want to see the past 12 hours. It should be really easy to do that.";
    let without_tail = "Date filtering is very limited, and there are some redundant types at the \
        bottom. The custom line should show a modal with a date and time selection, so not \
        only days but also time. Let's say I want to see the past 12 hours.";
    that!(!looks_truncated(without_tail, tail_lost));
    that!(!loses_content(without_tail, tail_lost));
    that!(drops_tail(without_tail, tail_lost));
    // The same cleanup with that sentence kept is correct and must ship.
    that!(!drops_tail(&format!("{without_tail} It should be really easy to do that."), tail_lost));
    // A respelling of the final word is not a deletion, in either direction.
    let respelled = "check the work tree before you rebase, and then run the whole suite again \
        against the staging database and the local work tree";
    that!(!drops_tail(
        "Check the worktree before you rebase, then run the whole suite again against the \
        staging database and the local worktree.", respelled));
    // Short dictations are not judged.
    that!(!drops_tail("Ship it today.", "um so i think we should just ship it um today yeah"));
    // A whole sentence gone from the middle or the end of a short dictation.
    let permissions = "Also, I don't understand why you're asking me to approve commands. Um, I have \
        bypass permissions on.";
    that!(drops_sentence(
        "also, I don't understand why you're asking me to approve commands", permissions));
    equal!(rejection("also, I don't understand why you're asking me to approve commands",
                                     permissions, false, &no_terms), Some(DROPPED_SENTENCE));
    that!(drops_sentence(
        "that's so chill. yeah, just say that we have gotten beta permission to test out the app",
        "That's so chill. Yeah, just say that we have gotten, um, beta permission to test out \
        the app. That's pretty exciting."));
    that!(!drops_sentence(permissions, permissions));
    // A self-correction across sentences keeps most of its words, and a short one is not judged.
    that!(!drops_sentence("Let's ship it Thursday.", "Let's ship it Friday. No, actually Thursday."));
    // Every demonstration the model is shown must pass, or the prompt teaches a rejection.
    for (user, cleaned) in FEW_SHOT.iter().chain(LOW_TOUCH_FEW_SHOT) {
        let shot_raw = spoken(user);
        that!(!drops_sentence(cleaned, shot_raw), "few-shot drops a sentence: {cleaned}");
        that!(!invents_content(cleaned, shot_raw), "few-shot invents words: {cleaned}");
    }
    // Verbatim from history: the model returned the text already in the field, twice in a row.
    let typed = "Okay, it's probably fine if you benched it on the same set, but it would help to also \
        train on the voice data";
    equal!(rejection(typed, "Or would it be fine keeping it on the text data?", false,
                                     &no_terms), Some(INVENTED));
    that!(!user_message(&AppContext { draft: typed.into(), ..context("claude", "Claude", "Claude") }, "so").contains(typed));
    // Verbatim from history, and it shipped: a 149-word dictation lost its whole closing sentence
    // and every guard stayed silent. Two holes: presence rather than position, and the prefix loosener.
    let ramble = "Also, yeah, the dedication needs to be really worked on. I don't know why words keep getting \
        cut off. I think it's the LLM being too aggressive. Like, it should be aggressive when doing \
        a bunch of intense cleanup. Like, uh, like, the goal is we're trying to transcribe to real \
        text and identify intent. But if we say some, like, chopped phrase, just to fill in a larger \
        phrase, such as, um, like 2nd is, which makes no sense out of context, but the user actually \
        wants to say 2nd is to fill in a phrase. Like, that should be fine. But if we say, but if \
        the LLM can understand the intent, like, oh, there's a lot of, like, there's a contradiction \
        in the paragraph, then the LLM should clean that up. There's stutters or, like, filler words \
        that aren't needed, then that's for the cleanup too.";
    let ramble_cut = "also, the dedication needs to be really worked on. I don't know why words keep getting cut \
        off. I think it's the LLM being too aggressive. it should be aggressive when doing a bunch \
        of intense cleanup. the goal is we're trying to transcribe to real text and identify intent. \
        but if we say some chopped phrase, just to fill in a larger phrase, such as, like 2nd is, \
        which makes no sense out of context, but the user actually wants to say 2nd is to fill in a \
        phrase. that should be fine. but if we say, but if the LLM can understand the intent, \
        there's a lot of there's a contradiction in the paragraph, then the LLM should clean that up";
    that!(!looks_truncated(ramble_cut, ramble));
    that!(!loses_content(ramble_cut, ramble));
    that!(drops_tail(ramble_cut, ramble));
    // The morphology the prefix loosener exists for still passes: one character of slack.
    that!(!drops_tail(
        "Check the snap region before you rebase, then run the whole suite again against the \
        staging database and the local snap region.",
        "check the snap regions before you rebase, and then run the whole suite again \
        against the staging database and the local snap regions"));

    // A dictation short enough to skip the model ships `rule_clean`, so `rule_clean` is what has to
    // keep the user's words. "Second is." was reported twice.
    that!(VERBATIM_WORDS >= 8);
    equal!(rule_clean("Second is.", false), "Second is.");
    equal!(rule_clean("Hello?", false), "Hello?");
    equal!(rule_clean("Well, right.", false), "Well, right.");
    // It is still a cleanup, not a pass-through: fillers and doubled words go.
    that!(rule_clean("Update the uh, this cookbook, Doc.", false).contains("this cookbook"));
    that!(!rule_clean("um does it uh does it work", false).contains("uh"));

    // Verbatim from history: the recognizer chose "four" over "for" by sound and formatted it as a
    // numeral, and the guard then threw away the only stage that could fix it.
    that!(!rewords_content("Just keep the best for and afterwards text.", "Just keep the best 4 and afterwards text.", &no_terms));
    that!(!rewords_content("push to dev, not prod", "push 2 dev not prod", &no_terms));
    // The exemption is a closed table, not a licence to rewrite numbers.
    that!(rewords_content("keep the best bits", "keep the best 4", &no_terms));
    that!(rewords_content("retry many times", "retry 3 times", &no_terms));
    // A real number the model spelled out stays legal in the other direction too.
    that!(!rewords_content("retry three times", "retry 3 times", &no_terms));

    // The floor has to clear the cleanup latency observed in the log, 280-729ms.
    that!(deadline_ms(0, false) > 729);
    that!(deadline_ms(47, false) > 729);
    // A long dictation still gets proportionally more.
    that!(deadline_ms(240, false) > 1510);
    equal!(deadline_ms(100_000, false), 2500);
    // Accurate resolves to a model several times the size, so it gets several times the budget.
    for words in [0, 12, 240, 100_000] {
        that!(deadline_ms(words, true) > deadline_ms(words, false) * 2);
    }

    // Recognizer bias comes from the words on screen, and a plain lowercase word in a code buffer
    // is the one a general model gets wrong ("query" heard as "quarry").
    let draft_terms = AppContext {
        draft: "const rows = await db.query(sql) // just make sure the cache and the query are warm".into(),
        ..context("Code", "Code", "db.ts")
    }
    .draft_terms();
    let place = |part: &str| draft_terms.iter().position(|term| term.contains(part));
    let has = |word: &str| draft_terms.iter().any(|term| term == word);
    that!(has("query") && has("cache"));
    that!(place("db.query").is_some());
    that!(place("db.query") < draft_terms.iter().position(|term| term == "query"));
    that!(!has("just") && !has("make") && !has("the"));

    // The /no_think switch goes on its own LINE. Glued to the transcript it reads as part of it,
    // and the low-touch rules promise every spoken word survives.
    let switched = with_thinking_off(vec![user("App: Terminal (coding)\nTranscript: revert the last commit")], "Qwen3-0.6B-Q8_0");
    let content = &switched[0].content;
    that!(content.ends_with("\n/no_think"), "the switch must sit on its own line");
    that!(content.contains("Transcript: revert the last commit\n"), "the transcript line must survive untouched");
    // Not a Qwen3 model, no switch: it would be a literal instruction to anything else.
    equal!(with_thinking_off(vec![user("hi")], "llama-3.2-3b")[0].content, "hi");
    // Small and careful families resolve the ids this app installs.
    equal!(pick(&["Qwen3-0.6B-Q8_0", "Qwen3-1.7B-Q8_0"], Cleanup::Fast), Some("Qwen3-0.6B-Q8_0"));
    equal!(pick(&["Qwen3-0.6B-Q8_0", "Qwen3-1.7B-Q8_0"], Cleanup::Accurate), Some("Qwen3-1.7B-Q8_0"));
}

// A dictation joins the text left of the caret: mid-sentence it goes in lowercase, a word stuck
// to the previous one gets a space, and an unreadable field changes nothing. Mirrors checkCaretJoin.
fn check_caret_join() {
    let joined = |text: &str, before: &str| {
        fit(text, Some(before), &strings(&["Northwind"]), |word| ["put", "was", "also", "the", "it"].contains(&word))
    };

    equal!(joined("Was fine.", "The build "), "was fine.");
    equal!(joined("Also the tests.", "and it passed, "), "also the tests.");
    equal!(joined("Put it back.", "It broke. "), "Put it back.");
    equal!(joined("Put it back.", "Did it break?"), " Put it back.");
    equal!(joined("Put it back.", "Line one\n"), "Put it back.");
    equal!(joined("Put it back.", "He said \"done.\" "), "Put it back.");
    equal!(joined("I think so.", "and "), "I think so.");
    equal!(joined("I'm in.", "and "), "I'm in.");
    equal!(joined("I’ll do it.", "and "), "I’ll do it.");
    equal!(joined("Northwind shipped.", "and "), "Northwind shipped.");
    equal!(joined("Sarah agreed.", "and "), "Sarah agreed.");
    equal!(joined("API calls failed.", "and "), "API calls failed.");
    equal!(joined("Was fine.", "the build"), " was fine.");
    equal!(joined(", then stop.", "go"), ", then stop.");
    equal!(joined("Was fine.", "("), "was fine.");
    equal!(joined("Was fine.", "@"), "was fine.");
    equal!(joined("Was fine.", "/"), "was fine.");
    equal!(joined("Was fine.", "a-"), "was fine.");
    equal!(joined("Was fine.", "你好"), "was fine.");
    equal!(joined("Was fine.", "\""), "Was fine.");
    equal!(joined("Put it back.", "see 5"), " put it back.");
    equal!(joined("Was fine.", ""), "Was fine.");
    equal!(fit("Was fine.", None, &[], |_| true), "Was fine.");
    // The real word list: common words go lowercase, names the list only capitalises do not.
    if !LOWERCASE_WORDS.is_empty() {
        that!(is_english("was") && is_english("also") && is_english("put"));
        that!(!is_english("sarah") && !is_english("monday"));
    }
}
