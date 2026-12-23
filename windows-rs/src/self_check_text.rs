use std::collections::HashSet;

use crate::app_settings::{StyleContext, WritingStyle, migrated_style};
use crate::context_detector::AppContext;
use crate::correction_watcher::substitution;
use crate::draft_cursor::DraftCursor;
use crate::llm_cleaner::apply_style;
use crate::llm_cleaner_guards::{allowed_terms, rewords_content};
use crate::llm_cleaner_prompts::{LOW_TOUCH_FEW_SHOT, lowercase_sentence_starts};
use crate::llm_cleaner_rules::{RepeatMode::{All, Cautious, Off}, numbered_list, rule_clean, strip_fillers};
use crate::llm_cleaner_vocabulary::{harmless, learnable, learned_words};
use crate::self_check::{context, equal, spoken, strings, that};

// Text checks that need no model: sentence casing, the low-touch invariant, what the dictionary
// learns from a hand-typed fix, the field's own name, numbered lists, and the draft.
pub fn run() {
    lowercase_sentences();
    styles();
    low_touch_invariant();
    corrections();
    field_label();
    numbered_lists();
    disfluency_rules();
    check_draft();
}

// The three kinds of word that must survive lowercasing sentence starts: the failure that matters
// is a capital eaten off a term the user put in the dictionary to get it spelled that way.
fn lowercase_sentences() {
    let vocab = strings(&["Kubernetes", "Northwind", "Priya"]);
    let cased = |text: &str| lowercase_sentence_starts(text, &vocab);

    equal!(cased("Run the tests. Then commit."), "run the tests. then commit.");
    // "I" keeps its capital wherever it lands.
    equal!(cased("I think it works"), "I think it works");
    equal!(cased("I thought I did that."), "I thought I did that.");
    equal!(cased("I'm on it. I'll check."), "I'm on it. I'll check.");
    // Dictionary terms, acronyms, and internal capitals all keep theirs.
    equal!(cased("Kubernetes crashed again"), "Kubernetes crashed again");
    equal!(cased("Ship it. Kubernetes is fine."), "ship it. Kubernetes is fine.");
    equal!(cased("API returned a 500"), "API returned a 500");
    equal!(cased("GitHub is down"), "GitHub is down");
    equal!(cased("Priya said no"), "Priya said no");
    // Only sentence starts: a capital mid-sentence is the speaker's, not ours to take.
    equal!(cased("we told Alice and Bob"), "we told Alice and Bob");
    equal!(cased("Ask Sam about it"), "ask Sam about it");
    // A full stop inside quotes still ends the sentence; a comma does not start one.
    equal!(cased("He said \"go.\" Then he left."), "he said \"go.\" then he left.");
    equal!(cased("First, Then second"), "first, Then second");
    // Newlines open a sentence, and the text is otherwise returned byte for byte.
    equal!(cased("One thing\nTwo things"), "one thing\ntwo things");
    equal!(cased(""), "");
    equal!(cased("   Spaced   out  "), "   spaced   out  ");
}

// The three styles, the old switches' migration, and which context a window lands in.
fn styles() {
    let vocab = strings(&["Kubernetes"]);
    let text = "Thanks for the update. I'll ask Kubernetes about it.";
    equal!(apply_style(text, WritingStyle::Formal, &vocab), text);
    equal!(apply_style("Ship it", WritingStyle::Formal, &vocab), "Ship it.");
    equal!(apply_style("Did it work?", WritingStyle::Formal, &vocab), "Did it work?");
    equal!(apply_style("One\nTwo", WritingStyle::Formal, &vocab), "One\nTwo");
    equal!(apply_style("Ship it. I think Sam agrees.", WritingStyle::VeryCasual, &vocab), "ship it. I think Sam agrees");
    equal!(apply_style("Kubernetes is down.", WritingStyle::VeryCasual, &vocab), "Kubernetes is down");
    equal!(apply_style(text, WritingStyle::Casual, &vocab), "Thanks for the update. I'll ask Kubernetes about it");
    equal!(apply_style(text, WritingStyle::VeryCasual, &vocab), "thanks for the update. I'll ask Kubernetes about it");
    // A question mark is the speaker's, in every style.
    equal!(apply_style("Are you in?", WritingStyle::Casual, &vocab), "Are you in?");

    equal!(migrated_style(true, true), Some(WritingStyle::VeryCasual));
    equal!(migrated_style(true, false), Some(WritingStyle::VeryCasual));
    equal!(migrated_style(false, true), Some(WritingStyle::Formal));
    equal!(migrated_style(false, false), None);

    equal!(WritingStyle::Formal.label(), "Formal.");
    equal!(WritingStyle::Casual.label(), "Casual");
    equal!(WritingStyle::VeryCasual.label(), "very casual");

    equal!(context("slack", "Slack", "").place(), Some(StyleContext::Messages));
    equal!(context("OUTLOOK", "Outlook", "Inbox").place(), Some(StyleContext::Email));
    equal!(context("thunderbird", "Thunderbird", "").place(), Some(StyleContext::Email));
    equal!(context("chrome", "Chrome", "Inbox (3) - me@example.com - Gmail").place(), Some(StyleContext::Email));
    equal!(context("chrome", "Chrome", "Docs").place(), Some(StyleContext::Other));
    equal!(context("Code", "VS Code", "main.cs").place(), None);
    equal!(context("WindowsTerminal", "Terminal", "").place(), None);
    equal!(context("notepad", "Notepad", "").place(), Some(StyleContext::Other));
}

// The coding path promises the model may only delete, repunctuate and respell; `rewords_content`
// makes that a fact. Every case here is one the few-shot demonstrates or the bench caught.
fn low_touch_invariant() {
    let reworded = |cleaned: &str, raw: &str| rewords_content(cleaned, raw, &HashSet::new());

    // The low-touch few-shot outputs must all satisfy the invariant they teach.
    for (user, cleaned) in LOW_TOUCH_FEW_SHOT {
        that!(!reworded(cleaned, spoken(user)), "few-shot violates the invariant: {cleaned}");
    }

    // Deleting fillers and rendering spoken symbols is what the path is for.
    that!(!reworded("Run the tests with --verbose, and then commit.",
                         "run the the tests with um dash dash verbose and then uh commit"));
    that!(!reworded("Check the .env file.", "check the dot env file"));
    // Numbers spoken as words, written as digits. "500s" keeps its plural.
    that!(!reworded("Capping at 30 seconds, retry on 500s.",
                         "capping at thirty seconds retry on five hundreds"));
    // Two spoken words respelled as one compound.
    that!(!reworded("A fixed backoff.", "a fixed back off"));
    // An identifier surviving verbatim is the whole point of the path.
    that!(!reworded("The FLAG_RETRY_V2 flag is on for 10 percent of orgs.",
                         "the flag retry v2 flag is on for 10 percent of orgs"));

    // ...and the failures. A swapped word is the one `looks_truncated` can never see: same length,
    // different meaning. Allowed only when the user handed us the term.
    that!(reworded("Run it against the query.", "run it against the quarry"));
    that!(!rewords_content("Run it against the query.", "run it against the quarry", &HashSet::from(["query".into()])));
    that!(!rewords_content("Push to prod.", "push to proud", &allowed_terms(&[], &strings(&["prod", "db.query"]))));
    // Reordering, which the prompt forbids and a length ratio cannot detect.
    that!(reworded("Warm the index then cache the query.", "cache the query then warm the index"));
    // An invented connective: the model writing rather than cleaning.
    that!(reworded("The spinner hangs. Furthermore, the session persists.",
                        "the spinner hangs the session persists"));
    // A compound may only be assembled from two adjacent words, never from two words at
    // opposite ends of the transcript.
    that!(reworded("Backoff.", "back it off"));

    // And the reason this is gated on the coding path: a good polish-path rewrite fails it.
    that!(reworded(
        "I tested the new build and the login flow is mostly working, but I found two issues. \
        First, the spinner never goes away. Second, when you log out it doesn't clear the session.",
        "okay so um i tested the new build and uh the login flow it's mostly working but i found \
        like two issues one is the spinner never goes away and two um when you log out it \
        doesn't clear the session"));
}

// Learning from a hand-typed fix, a new way to write to the dictionary, and the dictionary is the
// one thing that can turn a correct transcript into a wrong one. Both halves are checked: what
// counts as a correction, and what is worth keeping.
fn corrections() {
    let fix = |before: &str, after: &str| substitution(before, after).map(|fix| (fix.misheard, fix.corrected));
    let pair = |heard: &str, fixed: &str| Some((heard.to_owned(), fixed.to_owned()));
    let learned = |before: &str, after: &str| substitution(before, after).map(|fix| learned_words(&fix));

    // One word swapped in place is the whole signal.
    equal!(fix("ask Devy about the deploy", "ask Devi about the deploy"), pair("Devy", "Devi"));

    // Punctuation belongs to the sentence, not to the word that goes in the dictionary.
    equal!(fix("thanks, Devy.", "thanks, Devi."), pair("Devy", "Devi"));

    // Everything else is the user writing, and there is no telling which half of a rewrite was a
    // mishear. A second changed word, a word added, a word deleted: all none.
    equal!(fix("ask Devy about the deploy", "ask Devi about the release"), None);
    equal!(fix("ask Devy about it", "ask Devy about it today"), None);
    equal!(fix("ask Devy about it", "ask about it"), None);
    equal!(fix("same text", "same text"), None);

    // Worth keeping: a name the word list has never heard of, one edit away from what we wrote.
    that!(learnable("Devy", "Devi"));
    that!(!learnable("Bispr", "BisprBlow"));
    that!(learnable("kubernetis", "Kubernetes"));

    // Not worth keeping: in all three the recognizer produced real English, so it got the word
    // right as far as the word list can tell. "code" to "Xcode" turned "just put a code fix for
    // it" into "just put a Xcode Vite for it", and it is indistinguishable from "prod" to "proud".
    that!(!learnable("prod", "proud"));
    that!(!learnable("code", "Xcode"));
    that!(!learnable("shift", "Swift"));

    // Not a mishear at all: someone rewrote the word.
    that!(!learnable("send", "cancel"));
    that!(!learnable("Devi", "Devi"));

    // A word with a digit or an underscore is a variable name, not a dictated word.
    that!(!learnable("userId", "user_id"));

    // Up to three words for up to three words, so a name split or joined is learned too.
    equal!(fix("we use live kit here", "we use LiveKit here"), pair("live kit", "LiveKit"));
    equal!(learned("we use live kit here", "we use LiveKit here"), Some(strings(&["LiveKit"])));
    // A stretch that grew into other words is the user rewriting, and teaches nothing.
    equal!(learned("send it to finance", "send it to the accountants"), Some(Vec::new()));
    equal!(fix("meet me at noon", "meet you at dawn"), None);

    // A word that respells a dictation the user kept is not imported, nor one that only recases
    // it: "linear" in someone's maths is not the company.
    equal!(harmless(strings(&["Devi", "Kubernetes"]), &[], &strings(&["ask Devy about it", "Kubernetes is up"])), ["Kubernetes"]);
    that!(harmless(strings(&["Linear"]), &[], &strings(&["a linear fit"])).is_empty());
}

// The field's own name is context too, and it leads: in an empty message box it is all there is.
fn field_label() {
    let terms = AppContext { draft: "shipping this today".into(), field_label: "Message #platform-team".into(), ..context("slack", "Slack", "Slack") }.draft_terms();
    that!(terms.iter().any(|term| term == "#platform-team"), "{terms:?}");
    that!(terms.iter().any(|term| term == "shipping"), "{terms:?}");
}

// Spoken enumerations become numbered lists. The first case is a real dictation, and so are most
// of the false positives below.
fn numbered_lists() {
    equal!(numbered_list("One is Agent Connection, two is Agent First Utterance, three is Agent \
                     Second Utterance, and four is Agent System."),
                "1. Agent Connection\n2. Agent First Utterance\n3. Agent Second Utterance\n4. Agent System");
    equal!(numbered_list("There are three things, one, I want to do this, two, I want to do that, \
                     and three, I want to also do that."),
                "There are three things:\n1. I want to do this\n2. I want to do that\n3. I want to also do that");
    // The first number may sit mid-clause. This is the dictation that asked for the feature.
    equal!(numbered_list("If you say something like one, I want this, two, I want that."),
                "If you say something like:\n1. I want this\n2. I want that");
    equal!(numbered_list("The first one is the Canary. So one, how do I test it? Two, what does the data look like?"),
                "The first one is the Canary. So:\n1. How do I test it?\n2. What does the data look like?");
    // Ordinal words, a sentence per item, and prose after the last item. The polish few-shot turns
    // "one is ... two ..." into exactly this, so it is the shape the model path hands over.
    equal!(numbered_list("I found two issues. First, the spinner never goes away. Second, logging out \
                     keeps the session. We should fix those before Friday."),
                "I found two issues.\n1. The spinner never goes away.\n2. Logging out keeps the session.\n\nWe should fix those before Friday.");
    // Digits, the way a model writes them inline, and a full stop as the separator.
    equal!(numbered_list("Plan: 1. fix the build. 2. ship it."), "Plan:\n1. Fix the build.\n2. Ship it.");
    equal!(numbered_list("One. Fix the build. Two. Ship it."), "1. Fix the build.\n2. Ship it.");

    // Prose, all of it.
    let prose = [
        "I have two questions about the deploy.",
        "One more thing, can you check the logs?",
        "Bump it to version 1 2 3.",
        "When we go to steps one and two in the frontend, check the schema.",
        "For the agents that are implementing agents 1, 2, and 3, update the parameter.",
        "In the case of one, two, or three metrics, use one digital human.",
        "Testing, testing, one, two, three.",
        "One, two",
        "Two, I want that. Three, I want this.",
        "One, we're supposed to open agent settings.",
        "First, check the logs. Then restart it.",
        "This one is broken. Two, the build fails.",
        "We only need one. Two, the build fails.",
        "Upgrade to Gemini 2.5 Flash. 2.5 Flash is deprecated.",
    ];
    for text in prose {
        that!(numbered_list(text) == text, "became a list: {text}");
    }
    // Already formatted, by the model or the speaker.
    equal!(numbered_list("Steps:\n1. Build\n2. Ship"), "Steps:\n1. Build\n2. Ship");
}

// Filler "like", stutters and closed-class self-corrections that history.json showed surviving
// (2026-12-10, memory/cleanup-quality.md), and the real uses of "like" that must not go.
// Mirrors `checkDisfluencyRules` in SelfCheckText.swift.
fn disfluency_rules() {
    let rules = |text: &str| rule_clean(text, true);
    let post = |text: &str| strip_fillers(text, All);
    let model = |text: &str| strip_fillers(text, Cautious);
    equal!(model("It was the the tests"), "It was the tests");
    equal!(model("I had had enough"), "I had had enough");
    equal!(model("She knew that that was true"), "She knew that that was true");
    equal!(model("It was really really slow"), "It was really really slow");
    equal!(model("Will will arrive Friday"), "Will will arrive Friday");
    equal!(model("No no no, stop"), "No no no, stop");
    equal!(model("It is what it is is fine"), "It is what it is is fine");
    equal!(strip_fillers("the the tests", Off), "the the tests");
    equal!(rules("it costs thirty five, no, forty"), "It costs thirty five, no, forty");
    equal!(rules("it costs twenty-one, no, thirty"), "It costs twenty-one, no, thirty");
    equal!(post("sometimes they say like like, but why"), "sometimes they say like, but why");
    equal!(rules("I keep, like, like, messing it up."), "I keep messing it up.");
    equal!(post("an option to like um like add or remove"), "an option to like add or remove");
    equal!(post("like a simulation simulation view"), "like a simulation view");
    equal!(post("send me a link to that that spins it up"), "send me a link to that spins it up");
    equal!(rules("I, I think we should ship it"), "I think we should ship it");
    equal!(rules("the the tests pass"), "The tests pass");
    equal!(rules("Yep, yep."), "Yep, yep.");
    equal!(rules("Hello, hello."), "Hello, hello.");
    equal!(rules("It was really, really slow."), "It was really, really slow.");
    equal!(post("Like you're just putting random text here."), "You're just putting random text here.");
    equal!(post("We are spending. Like why can't we cut it?"), "We are spending. Why can't we cut it?");
    equal!(post("It looks bad. Like make it read more natural."), "It looks bad. Make it read more natural.");
    equal!(post("and like we're not done"), "and we're not done");
    equal!(post("so the agents can like easily use that"), "so the agents can easily use that");
    equal!(post("it is like really slow"), "it is really slow");
    equal!(post("you are gonna like actually provide data"), "you are gonna actually provide data");
    let keep = [
        "I like it.", "It looks like rain.", "Do it like this.", "Like this customer issue.",
        "Like I said, it works.", "Like we did last time.", "I would like to go.",
        "It sounds like really bad news.", "I used to like really spicy food.",
        "You can like really obscure bands.", "People like you.", "Something like that.",
        "Feels like a bug.", "Try it and like it.", "Like what?",
    ];
    for text in keep {
        that!(rules(text) == text, "real like eaten: {text}");
    }
    equal!(rules("send it Tuesday, no, Wednesday"), "Send it Wednesday");
    equal!(rules("meet at 2 actually 3"), "Meet at 3");
    equal!(rules("we need two, no, three, sorry, four servers"), "We need four servers");
    equal!(rule_clean("send it Tuesday, no, Wednesday", false), "Send it Tuesday, no, Wednesday");
    equal!(rules("There's one, no one else."), "There's one, no one else.");
    equal!(rules("Is it Tuesday? No, Wednesday."), "Is it Tuesday? No, Wednesday.");
    equal!(rules("Friday, no meetings."), "Friday, no meetings.");
    equal!(rules("We could do Redis, or actually Postgres."), "We could do Redis, or actually Postgres.");
}

// How many steps a cleanup takes with the transcript as its draft. One step per word means the
// cursor lost its place and the draft does nothing.
fn check_draft() {
    let steps = |transcript: &str, reply: &str| {
        let mut ids: Vec<String> = Vec::new();
        let mut token = |word: &str| {
            let known = ids.iter().position(|id| id == word);
            known.unwrap_or_else(|| {
                ids.push(word.into());
                ids.len() - 1
            }) as i32
        };
        let source = transcript.split(' ').map(&mut token).collect();
        let wanted: Vec<i32> = reply.split(' ').map(&mut token).collect();
        let text = |token: i32| ids[token as usize].clone();
        let mut cursor = DraftCursor::new(source, text);
        let (mut steps, mut at) = (0, 0);
        while at < wanted.len() {
            cursor.accept(wanted[at], &text(wanted[at]));
            at += 1;
            let guess = cursor.next().to_vec();
            let right = guess.iter().zip(&wanted[at..]).take_while(|(guess, wanted)| guess == wanted).count();
            for &token in &wanted[at..at + right] {
                cursor.accept(token, &text(token));
            }
            at += right;
            cursor.checked(right == guess.len());
            steps += 1;
        }
        steps
    };
    equal!(steps("a b c d e f g h", "a b c d e f g h"), 1);
    // A dropped filler, a new capital, and a comma the reply added or replaced.
    equal!(steps("a b um c d e f g", "a b c d e f g"), 2);
    equal!(steps("so a b c d e f", "A b c d e f"), 1);
    equal!(steps("a b c d e f", "a b , c d e f"), 2);
    equal!(steps("a b . c d e f", "a b , c d e f"), 2);
    // Repeated words are placed by the words before them.
    equal!(steps("the a b the c d um the e f g h", "the a b the c d the e f g h"), 2);
    // Nothing in common costs nothing extra.
    equal!(steps("a b c", "x y z"), 3);
}
