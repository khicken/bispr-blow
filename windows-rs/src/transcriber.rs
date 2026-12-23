use crate::text::{re, replace};

// Drops the ellipsis the recognizer writes where the speaker paused: punctuation it invented,
// not a word anybody said, and it does two kinds of damage. It reaches the cursor ("again to
// see... If we already offloaded this work" is verbatim from history), because cleanup is told
// never to WRITE an ellipsis and so copies this one through. Worse, it disarms a guard:
// `looks_truncated` reads an ellipsis in the transcript as proof the speaker dictated one, so on
// any dictation containing a pause a model that trailed off sailed through. Fixing it at the
// source is what keeps that check armed.
//
// Three dots minimum, so a spoken relative path ("dot dot slash src") is not eaten. The
// following word keeps its case — lowercasing blindly here would ruin "see... Kubernetes".
pub fn without_pause_marks(text: &str) -> String {
    let text = replace(re!(r"\s*(\.{3,}|…)\s*"), text, " ");
    replace(re!(r"\s{2,}"), &text, " ").trim().into()
}
