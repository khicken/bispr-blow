import AppKit
import AVFoundation
import Carbon.HIToolbox
import CoreGraphics
import FluidAudio
import Foundation
import SwiftUI

// `BisprBlow --self-check`: asserts the text logic that silently loses user words if it breaks.
// `precondition`, not `assert` — release builds strip asserts.
enum SelfCheck {
    static func run() {
        let raw = "okay so um i tested the new build and uh the login flow it's mostly working "
            + "but i found like two issues one is the spinner never goes away and two um when "
            + "you log out it doesn't clear the session so we should fix those before friday"

        // Trailing off, or coming back half-length, means content was dropped.
        precondition(LLMCleaner.looksTruncated("We should update the prompt and tailor...", raw: raw))
        precondition(LLMCleaner.looksTruncated("I tested the new build and found two issues.", raw: raw))
        // Elision mid-sentence, on a short dictation — "what's in this PR?" became "...".
        precondition(LLMCleaner.looksTruncated(
            "Yeah, wait... Can you see the link again?",
            raw: "Yeah, wait, what's in this PR? Can you see the link again?"))
        // An ellipsis the speaker actually dictated is not the model's doing.
        precondition(!LLMCleaner.looksTruncated("Wait... never mind.", raw: "wait ... never mind"))
        // A leaked reasoning trace, or the model answering instead of cleaning, runs long.
        precondition(LLMCleaner.looksTruncated(
            "Okay, let me tackle this. The user is dictating in Slack and wants the transcript "
            + "cleaned. First I should check for filler words, then apply the style rules for "
            + "chat, then make sure the question is preserved rather than answered.",
            raw: "yeah wait what's in this PR"))
        precondition(!LLMCleaner.looksTruncated(
            "I tested the new build and the login flow is mostly working, but I found two issues. "
            + "First, the spinner never goes away. Second, when you log out it doesn't clear the "
            + "session. We should fix those before Friday.", raw: raw))
        // Short dictations legitimately shrink a lot.
        precondition(!LLMCleaner.looksTruncated("Does it work?", raw: "um does it uh does it work"))
        // Filler-stuffed speech is measured against the transcript with the fillers already gone:
        // qwen3-0.6b cleaned this correctly and the guard threw the result away.
        let stuffed = "um um so uh uh i think we should just ship it um today and see what breaks"
        precondition(!LLMCleaner.looksTruncated(
            "We should ship it today and see what breaks.", raw: stuffed))
        // A one-line summary of the same transcript still is.
        precondition(LLMCleaner.looksTruncated("Ship it today.", raw: stuffed))

        precondition(LLMCleaner.ruleClean("um the the tests uh pass") == "The tests pass")
        // Stacked fillers: the per-filler pass eats the space it matched on, so "uh uh" kept its
        // second "uh" until the repeated-word collapse moved ahead of it.
        precondition(LLMCleaner.ruleClean("um um so uh uh we should just ship it")
                     == "So we should just ship it")

        // Fillers the model left in its own output. Reported live: "like" and "uh" reaching the
        // cursor, from a reply the truncation guard accepted, so cleanup ran and simply missed them.
        precondition(LLMCleaner.stripFillers("It was, like, really slow.") == "It was really slow.")
        precondition(LLMCleaner.stripFillers("Too high. Like, way too high.") == "Too high. Way too high.")
        precondition(LLMCleaner.stripFillers("It ships Friday, you know.") == "It ships Friday.")
        // ...and the same words in their real senses are never touched. Losing one of these is
        // worse than leaving every filler in.
        precondition(LLMCleaner.stripFillers("I like it, and it looks like a bug, something like that.")
                     == "I like it, and it looks like a bug, something like that.")
        precondition(LLMCleaner.stripFillers("Do you know the answer?") == "Do you know the answer?")
        precondition(LLMCleaner.stripFillers("Ship it and like the post.") == "Ship it and like the post.")

        // Dictionary respelling is code, not the model: at 0.6B the prompt's vocabulary line went
        // unapplied on every real dictation, so the substitution runs after the model.
        let vocab = ["Rohin", "Devi", "Claude", "worktree", "Kubernetes"]
        // One edit away respells; exact letters in the wrong case take the dictionary casing.
        precondition(LLMCleaner.applyVocabulary("Ask Devy about it.", vocabulary: vocab)
                     == "Ask Devi about it.")
        precondition(LLMCleaner.applyVocabulary("ask claude to fix it", vocabulary: vocab)
                     == "ask Claude to fix it")
        // Nothing respells by sound. "Robin" is a real word, so it stays even beside a fixed "Devy":
        // the phonetic tier that used to take it made 0 fixes over 500 real dictations and only ever
        // rewrote the real words next to a fix. Heard-as at the recognizer is the way to get Rohin.
        precondition(LLMCleaner.applyVocabulary("My name is Robin Devy.", vocabulary: vocab)
                     == "My name is Robin Devi.")
        let neighbours = ["Vercel", "frontend", "BisprBlow", "prod", "dev", "repo", "Claude", "worktree"]
        precondition(LLMCleaner.applyVocabulary("We move the front end from Versel.", vocabulary: neighbours)
                     == "We move the frontend from Vercel.")
        precondition(LLMCleaner.applyVocabulary("Ask Claude to open the Bisperblo works tree.",
                                                vocabulary: neighbours)
                     == "Ask Claude to open the BisprBlow works tree.")
        precondition(LLMCleaner.applyVocabulary("a token bucket per api key",
                                                vocabulary: ["Vite", "API", "git"])
                     == "a token bucket per API key")
        // Not every robin is Rohin and not every cloud is Claude.
        precondition(LLMCleaner.applyVocabulary("a robin in the garden", vocabulary: vocab)
                     == "a robin in the garden")
        precondition(LLMCleaner.applyVocabulary("push it to cloud storage", vocabulary: vocab)
                     == "push it to cloud storage")
        // A word the recognizer got RIGHT is never respelled, however close it sits to a term:
        // levenshtein("code", "xcode") is 1, and "just put a code fix for it" shipped as "just put a
        // Xcode Vite for it". Being real English disqualifies it, not being long — "Devy" above is
        // four letters and must still respell.
        precondition(LLMCleaner.applyVocabulary("just put a code fix for it",
                                                vocabulary: ["Xcode", "Vite"])
                     == "just put a code fix for it")
        precondition(LLMCleaner.applyVocabulary("i sent you a gift",
                                                vocabulary: ["git"]) == "i sent you a gift")
        precondition(LLMCleaner.applyVocabulary("hold shift and click",
                                                vocabulary: ["Swift"]) == "hold shift and click")
        let plain = "open the cloud doc, then blow it up and get the hub working"
        precondition(LLMCleaner.applyVocabulary(plain, vocabulary: AppSettings.builtInWords) == plain)
        precondition(LLMCleaner.applyVocabulary("ask claude in github",
                                                vocabulary: AppSettings.builtInWords)
                     == "ask Claude in GitHub")
        // A join leaves its neighbours alone: "Says North Wind for all six." once went out as "git
        // northwind Vite all six."
        precondition(LLMCleaner.applyVocabulary("Says North Wind for all six.",
                                                vocabulary: ["northwind", "git", "Vite"])
                     == "Says northwind for all six.")
        precondition(LLMCleaner.applyVocabulary("not just say North Wind everywhere",
                                                vocabulary: ["northwind", "git", "Prettier"])
                     == "not just say northwind everywhere")
        // An inflection of a term is the term: "docs" must not be respelled to "doc".
        precondition(LLMCleaner.applyVocabulary("can you run the docs page locally",
                                                vocabulary: ["doc", "dev", "Vite"])
                     == "can you run the docs page locally")
        // The guard is the word list, so its absence must not be silent.
        precondition(!LLMCleaner.englishWords.isEmpty,
                     "/usr/share/dict/words is missing — vocabulary respelling is unguarded")
        // Two words that concatenate into a term join.
        precondition(LLMCleaner.applyVocabulary("commit the work tree changes", vocabulary: vocab)
                     == "commit the worktree changes")
        // Short words never respell: "def" in a terminal is a Python keyword, not a mishearing
        // of "dev". Identifiers and anything with an inner capital are likewise untouchable.
        precondition(LLMCleaner.applyVocabulary("def main", vocabulary: ["dev"]) == "def main")
        precondition(LLMCleaner.applyVocabulary("run FLAG_RETRY_V2 now", vocabulary: ["flagRetry"])
                     == "run FLAG_RETRY_V2 now")

        // Recognizer homophones, from the real transcript "...merged into Maine". Whole-word, and it
        // runs with an empty dictionary since it is not an entry — putting "main" in the dictionary
        // would drag the rhymes along at edit distance 1.
        precondition(LLMCleaner.applyVocabulary("merge it into Maine.", vocabulary: [])
                     == "merge it into main.")
        precondition(LLMCleaner.applyVocabulary("rebase onto Maine", vocabulary: vocab)
                     == "rebase onto main")
        precondition(LLMCleaner.applyVocabulary("check the mail in the rain", vocabulary: vocab)
                     == "check the mail in the rain")

        // The trailing period comes off in the casual styles, but only a lone final full
        // stop: question marks carry meaning and a trailing identifier keeps its dots.
        precondition(LLMCleaner.droppingTrailingPeriod("Blue Jays.") == "Blue Jays")
        precondition(LLMCleaner.droppingTrailingPeriod("Did the deploy work?") == "Did the deploy work?")
        precondition(LLMCleaner.droppingTrailingPeriod("Ship it. Then tag it") == "Ship it. Then tag it")
        precondition(LLMCleaner.droppingTrailingPeriod("tail app.log") == "tail app.log")
        // Bare "like" mid-sentence is deliberately left in: "or like the task bar" is filler and
        // "and like the post" is a verb, and only what precedes the conjunction tells them apart.
        precondition(LLMCleaner.stripFillers("the system tray or like the task bar")
                     == "the system tray or like the task bar")

        // A leading-dot filename must survive the tidy pass, which used to glue the dot to the word
        // before it — read in the bench as the model "missing '.env'" when the model had it right.
        precondition(LLMCleaner.stripFillers("check the .env file") == "check the .env file")
        precondition(LLMCleaner.stripFillers("cd ../src and run it") == "cd ../src and run it")
        precondition(LLMCleaner.stripFillers("open .gitignore and .env") == "open .gitignore and .env")
        // ...while punctuation that really is terminal still gets pulled back.
        precondition(LLMCleaner.stripFillers("It was really slow .") == "It was really slow.")
        precondition(LLMCleaner.stripFillers("Ship it , then commit") == "Ship it, then commit")

        // Interjections nothing used to look for, and the stray full stop they left behind.
        precondition(LLMCleaner.stripFillers("Oh. Uh. The login flow is broken.")
                     == "The login flow is broken.")
        precondition(LLMCleaner.ruleClean("oh so i think we should ship it")
                     == "So i think we should ship it")
        precondition(LLMCleaner.stripFillers("It's fine. Oh and also the spinner hangs.")
                     == "It's fine. And also the spinner hangs.")
        // Both fillers go, not just the first: the marker counts as a word boundary.
        precondition(LLMCleaner.ruleClean("um uh the tests pass") == "The tests pass")
        // "oh" inside a word is not an interjection.
        precondition(LLMCleaner.stripFillers("Ohio and Ahmed shipped it") == "Ohio and Ahmed shipped it")
        // Deliberate phrase repetition collapsing on a short dictation trips the truncation guard:
        // "Blue Jays, Blue Jays, Blue Jays" reached the cursor as "blue Jays." with every guard
        // silent, because under 12 words nothing was checked at all.
        precondition(LLMCleaner.looksTruncated("blue Jays.", raw: "Blue Jays, Blue Jays, Blue Jays"))
        // ...while legitimate short cleanups still clear the floor: heavy filler stripping and a
        // resolved self-correction both land at or above half the spoken words.
        precondition(!LLMCleaner.looksTruncated("Does it work?", raw: "um does it uh does it work"))
        precondition(!LLMCleaner.looksTruncated("at 3", raw: "at 2 actually 3"))

        // A filler between commas takes one comma with it, not neither — "decide,," reached the
        // cursor twice from real dictations before this collapsed.
        precondition(LLMCleaner.stripFillers("Basically, um, we want the script")
                     == "Basically, we want the script")
        precondition(LLMCleaner.stripFillers("a smaller model decide, oh, this seems incoherent")
                     == "a smaller model decide, this seems incoherent")
        // After a word no clause ends on, neither comma was real.
        precondition(LLMCleaner.stripFillers("the format is, um, standard")
                     == "the format is standard")
        precondition(LLMCleaner.stripFillers("because, uh, it's slow") == "because it's slow")
        // A filler that brought its own comma takes it along, or the comma lands against the previous
        // one ("Update the uh, this cookbook, Doc." → "Update the, this cookbook, Doc."). A dictation
        // at or under `LLMCleaner.verbatimWords` never reaches the model, so `ruleClean` is its only
        // pass and the stranded comma goes straight to the cursor.
        precondition(LLMCleaner.stripFillers("Update the uh, this cookbook, Doc.")
                     == "Update the this cookbook, Doc.")

        precondition(LLMCleaner.sanitize("```\nhello\n```", fallback: "x") == "hello")
        precondition(LLMCleaner.sanitize("", fallback: "fallback") == "fallback")

        // No em dash reaches the cursor, spaced or not. The few-shot demonstrates the comma, so
        // this is the backstop rather than the mechanism.
        precondition(LLMCleaner.sanitize("both — I don't know", fallback: "") == "both, I don't know")
        precondition(LLMCleaner.sanitize("both—I don't know", fallback: "") == "both, I don't know")
        precondition(!LLMCleaner.lowTouchFewShot.contains { $0.1.contains("—") })
        precondition(!LLMCleaner.fewShot.contains { $0.1.contains("—") })

        checkLowercaseSentences()
        checkWritingStyles()
        checkNumberedList()
        checkDisfluencyRules()
        checkSpokenPunctuation()
        checkBullets()
        checkSpokenQuotes()
        // Given both spellings, Parakeet's rescorer writes the spaced one. Unrelated phrases stay.
        precondition(Parakeet.boostable(["Bispr Blow", "BisprBlow", "Claude Code", "Claude"])
            == ["BisprBlow", "Claude Code", "Claude"])
        // Verbatim from the rescorer on the user's clips. Real words it took: refused.
        for (heard, term) in [("code", "Xcode"), ("model", "Modal"), ("error", "Terraform"),
                              ("strip", "Stripe"), ("Claude and", "Claude Code"), ("models", "Modal"),
                              ("code's", "Xcode's")] {
            precondition(!Parakeet.isMishear(heard, of: term), "\(heard) → \(term)")
        }
        // Mishears, compounds and known aliases: kept.
        for (heard, term) in [("Superbase", "Supabase"), ("web hook", "webhook"), ("CI CD", "CI/CD"),
                              ("We're cell", "Vercel"), ("clod.", "Claude"), ("Visperblow", "BisprBlow")] {
            precondition(Parakeet.isMishear(heard, of: term), "\(heard) → \(term)")
        }
        // A real word the user said is a mishear of their term: allowed, and only for that term.
        let learned = Parakeet.aliases(["krishin": ["Christian"], "bisprblow": ["bisp for blow"]])
        precondition(learned["bisprblow"] == ["bisp for blow"], "FluidAudio needs the alias's spaces")
        precondition(Parakeet.isMishear("bisp for blow", of: "BisprBlow", aliases: learned))
        precondition(Parakeet.isMishear("Christian.", of: "Krishin", aliases: learned))
        precondition(!Parakeet.isMishear("Christian", of: "Krishy", aliases: learned))
        precondition(!Parakeet.isMishear("Christian", of: "Krishin"))
        // Listed out of text order, as the rescorer does; punctuation the heard word carried stays.
        precondition(Parakeet.applying([("web hook", "webhook"), ("Superbase", "Supabase"), ("clod.", "Claude")],
                                       to: "Superbase web hook, ask clod.")
            == "Supabase webhook, ask Claude.")
        precondition(Parakeet.applying([("Versel", "Vercel")], to: "no such word") == nil)
        // Whole words only, so an alias cannot land inside a longer word.
        precondition(Parakeet.applying([("quad", "Claude")], to: "the quadrant, then quad")
            == "the quadrant, then Claude")
        precondition(Parakeet.applying([("clod.", "Claude")], to: "say \"clod.\" twice") == "say \"Claude.\" twice")
        // The recognizer marks a pause with an ellipsis. Verbatim from history: while it sat in the
        // transcript it also switched off looksTruncated's elision check on that dictation.
        precondition(Transcriber.withoutPauseMarks(
            "You check blue jet bottles again to see... If we already offloaded this work.")
            == "You check blue jet bottles again to see If we already offloaded this work.")
        precondition(Transcriber.withoutPauseMarks("wait … never mind") == "wait never mind")
        precondition(Transcriber.withoutPauseMarks("so anyway...") == "so anyway")
        // Two dots are left alone: a spoken relative path is not a pause.
        precondition(Transcriber.withoutPauseMarks("cd ../src") == "cd ../src")
        // ...and with the marker gone, the guard it used to disarm is armed again.
        precondition(LLMCleaner.looksTruncated(
            "I tested the build and...",
            raw: Transcriber.withoutPauseMarks("i tested the build and uh the login flow was "
                                              + "mostly working... but the spinner never stopped")))

        // Verbatim from history: 45 words in, 24 out, the whole second half deleted — and it PASSED
        // looksTruncated, because 24 clears 55% of the filler-stripped 40 by two words.
        let halfLost = "In the text section, we should also add a formatting option to like reduce "
            + "commas, like then, I don't know, or do like punctuation. So if it's on, it would be "
            + "like one of my punctuation. I I don't know, justice system problem or something."
        let firstHalfOnly = "In the text section, we should also add a formatting option to like "
            + "reduce commas, like then, I don't know, or do like punctuation."
        precondition(!LLMCleaner.looksTruncated(firstHalfOnly, raw: halfLost), "the old guard let this through")
        precondition(LLMCleaner.losesContent(firstHalfOnly, raw: halfLost), "half the dictation is gone")
        // A correct cleanup of the same transcript keeps the content and must not be rejected.
        precondition(!LLMCleaner.losesContent(
            "In the text section, we should also add a formatting option to reduce commas, or adjust "
            + "punctuation. So if it's on, it would adjust my punctuation. I don't know, just a "
            + "system problem or something.", raw: halfLost))
        // Filler-heavy speech compressed hard is not content loss: every content word is still there.
        precondition(!LLMCleaner.losesContent(
            "I tested the new build and the login flow is mostly working, but I found two issues. "
            + "First, the spinner never goes away. Second, when you log out it doesn't clear the "
            + "session. We should fix those before Friday.", raw: raw))
        // Too short to judge — one dropped word would swing the ratio past any threshold.
        precondition(!LLMCleaner.losesContent("Does it work?", raw: "um does it uh does it work"))

        // Verbatim, and it reproduced every run: the last sentence simply gone, at 88% of the words
        // and ~90% content recall, so both ratios above pass it. Position is what sees it.
        let tailLost = "Date filtering is very limited, and there is some redundant types at the "
            + "bottom. The custom line should be a, should show a modal that will show, like, a date "
            + "selection and time selection. So not only it'll be days, but also time. Like, let's "
            + "say I want to see the past 12 hours. It should be really easy to do that."
        let withoutTail = "Date filtering is very limited, and there are some redundant types at the "
            + "bottom. The custom line should show a modal with a date and time selection, so not "
            + "only days but also time. Let's say I want to see the past 12 hours."
        precondition(!LLMCleaner.looksTruncated(withoutTail, raw: tailLost), "88% of the words")
        precondition(!LLMCleaner.losesContent(withoutTail, raw: tailLost), "~90% content recall")
        precondition(LLMCleaner.dropsTail(withoutTail, raw: tailLost), "the last sentence is gone")
        // The same cleanup with that sentence kept is correct and must ship.
        precondition(!LLMCleaner.dropsTail(withoutTail + " It should be really easy to do that.",
                                           raw: tailLost))
        // A respelling of the final word is not a deletion, in either direction.
        let respelled = "check the work tree before you rebase, and then run the whole suite again "
            + "against the staging database and the local work tree"
        precondition(!LLMCleaner.dropsTail(
            "Check the worktree before you rebase, then run the whole suite again against the "
            + "staging database and the local worktree.", raw: respelled))
        // Short dictations are not judged: the last word is as likely to be a discarded "yeah".
        precondition(!LLMCleaner.dropsTail("Ship it today.", raw: "um so i think we should just ship "
                                           + "it um today yeah"))
        // A whole sentence gone from the middle or the end of a short dictation. Verbatim from
        // history.json, and every other guard passes both.
        let permissions = "Also, I don't understand why you're asking me to approve commands. Um, I have "
            + "bypass permissions on."
        precondition(LLMCleaner.dropsSentence(
            "also, I don't understand why you're asking me to approve commands", raw: permissions))
        precondition(LLMCleaner.rejection("also, I don't understand why you're asking me to approve commands",
                                          raw: permissions, lowTouch: false, allowed: []) == .droppedSentence)
        precondition(LLMCleaner.dropsSentence(
            "that's so chill. yeah, just say that we have gotten beta permission to test out the app",
            raw: "That's so chill. Yeah, just say that we have gotten, um, beta permission to test out "
            + "the app. That's pretty exciting."))
        precondition(!LLMCleaner.dropsSentence(permissions, raw: permissions))
        // A self-correction across sentences keeps most of its words, and a short one is not judged.
        precondition(!LLMCleaner.dropsSentence("Let's ship it Thursday.",
                                               raw: "Let's ship it Friday. No, actually Thursday."))
        // Every demonstration the model is shown must pass, or the prompt teaches a rejection.
        for (user, cleaned) in LLMCleaner.fewShot + LLMCleaner.lowTouchFewShot {
            let raw = String(user.split(separator: "\n").last!.dropFirst("Transcript: ".count))
            precondition(!LLMCleaner.dropsSentence(cleaned, raw: raw), "few-shot drops a sentence: \(cleaned)")
            precondition(!LLMCleaner.inventsContent(cleaned, raw: raw), "few-shot invents words: \(cleaned)")
        }
        // Long dictations in Fast mode: whole sentences in order, nothing lost between pieces.
        let long = "We want 10% traffic. " + String(repeating: "word ", count: 28) + "end. Is this true? It is v2.5 now."
        precondition(LLMCleaner.pieces(long).joined(separator: " ") == long)
        precondition(LLMCleaner.pieces(long).count == 3)
        precondition(LLMCleaner.dropsAnyContent("Fix the header.", raw: "Fix the header and the collapsible."))
        precondition(LLMCleaner.dropsAnyContent("Send the report to finance today.",
                                                raw: "Send the report to finance today. And make sure we have all of them."))
        precondition(LLMCleaner.dropsAnyContent("Do ship it to users today.", raw: "Do not ship it to users today."))
        precondition(LLMCleaner.dropsAnyContent("Ship it to the users today.", raw: "Ship it to the 10 users today."))
        precondition(!LLMCleaner.dropsAnyContent("Don't ship it to users.", raw: "Do not ship it to users."))
        precondition(LLMCleaner.joined(["Get these:\n- milk\n- eggs", "Then call me."])
                     == "Get these:\n- milk\n- eggs\nThen call me.")
        precondition(!LLMCleaner.dropsAnyContent("Fix the header, and the collapsible.",
                                                 raw: "fix the header and the collapsible"))
        // Verbatim from history: the model returned the text already in the field, twice in a row.
        let typed = "Okay, it's probably fine if you benched it on the same set, but it would help to also "
            + "train on the voice data"
        precondition(LLMCleaner.rejection(typed, raw: "Or would it be fine keeping it on the text data?",
                                          lowTouch: false, allowed: []) == .invented)
        precondition(!LLMCleaner.userMessage(
            context: AppContext(bundleID: "", appName: "Claude", windowTitle: "", draft: typed),
            transcript: "so").contains(typed))
        // Verbatim from history, and it shipped: a 149-word dictation lost its whole closing sentence
        // and every guard stayed silent. Real strings rather than a paraphrase, because a shortened
        // stand-in trips `losesContent` and stops demonstrating the hole. Two holes, both pinned here.
        // One: presence, not position — "cleanup" is the last content word and also appears 90 words
        // earlier, so scanning the whole output found it at index 38 of 128. Two: the prefix loosener
        // — "clean" is a five-character prefix of "cleanup", so "...should clean that up" passed.
        let ramble = "Also, yeah, the dedication needs to be really worked on. I don't know why words keep getting "
            + "cut off. I think it's the LLM being too aggressive. Like, it should be aggressive when doing "
            + "a bunch of intense cleanup. Like, uh, like, the goal is we're trying to transcribe to real "
            + "text and identify intent. But if we say some, like, chopped phrase, just to fill in a larger "
            + "phrase, such as, um, like 2nd is, which makes no sense out of context, but the user actually "
            + "wants to say 2nd is to fill in a phrase. Like, that should be fine. But if we say, but if "
            + "the LLM can understand the intent, like, oh, there's a lot of, like, there's a contradiction "
            + "in the paragraph, then the LLM should clean that up. There's stutters or, like, filler words "
            + "that aren't needed, then that's for the cleanup too."
        let rambleCut = "also, the dedication needs to be really worked on. I don't know why words keep getting cut "
            + "off. I think it's the LLM being too aggressive. it should be aggressive when doing a bunch "
            + "of intense cleanup. the goal is we're trying to transcribe to real text and identify intent. "
            + "but if we say some chopped phrase, just to fill in a larger phrase, such as, like 2nd is, "
            + "which makes no sense out of context, but the user actually wants to say 2nd is to fill in a "
            + "phrase. that should be fine. but if we say, but if the LLM can understand the intent, "
            + "there's a lot of there's a contradiction in the paragraph, then the LLM should clean that up"
        precondition(!LLMCleaner.looksTruncated(rambleCut, raw: ramble), "82% of the words")
        precondition(!LLMCleaner.losesContent(rambleCut, raw: ramble), "the tail repeats the body")
        precondition(LLMCleaner.dropsTail(rambleCut, raw: ramble), "the closing sentence is gone")
        // The morphology the prefix loosener exists for still passes: one character of slack.
        precondition(!LLMCleaner.dropsTail(
            "Check the snap region before you rebase, then run the whole suite again against the "
            + "staging database and the local snap region.",
            raw: "check the snap regions before you rebase, and then run the whole suite again "
            + "against the staging database and the local snap regions"))

        // Both dictation cues have to resolve: a misspelled or removed system sound makes
        // `NSSound(named:)` nil and `playSound` a silent no-op with nothing in the log. `Tink` is
        // asserted absent because it is the tick macOS plays for a rejected keystroke.
        precondition(NSSound(named: "Purr") != nil, "the start cue is missing")
        precondition(NSSound(named: "Pop") != nil, "the end cue is missing")

        // A dictation short enough to skip the model (`LLMCleaner.verbatimWords`) ships `ruleClean`,
        // so `ruleClean` is what has to keep the user's words. "Second is." was reported twice: the
        // model returned "Second." and no guard could see a two-letter word go.
        precondition(LLMCleaner.verbatimWords >= 8, "8 is where this user's history turns over")
        precondition(LLMCleaner.ruleClean("Second is.") == "Second is.")
        precondition(LLMCleaner.ruleClean("Hello?") == "Hello?", "a question stays a question")
        precondition(LLMCleaner.ruleClean("Well, right.") == "Well, right.")
        // It is still a cleanup, not a pass-through: fillers and doubled words go.
        precondition(LLMCleaner.ruleClean("Update the uh, this cookbook, Doc.")
                        .contains("this cookbook"), "the content survives")
        precondition(!LLMCleaner.ruleClean("um does it uh does it work").contains("uh"))

        checkLowTouchInvariant()

        // Verbatim from history: the recognizer chose "four" over "for" by sound and formatted it as
        // a numeral, and the guard then threw away the only stage that could fix it.
        precondition(!LLMCleaner.rewordsContent("Just keep the best for and afterwards text.",
                                                raw: "Just keep the best 4 and afterwards text."))
        precondition(!LLMCleaner.rewordsContent("push to dev, not prod", raw: "push 2 dev not prod"))
        // The exemption is a closed table, not a licence to rewrite numbers.
        precondition(LLMCleaner.rewordsContent("keep the best bits", raw: "keep the best 4"))
        precondition(LLMCleaner.rewordsContent("retry many times", raw: "retry 3 times"))
        // A real number the model spelled out stays legal in the other direction too.
        precondition(!LLMCleaner.rewordsContent("retry three times", raw: "retry 3 times"))

        // The floor has to clear the cleanup latency observed in the log — 280-729ms, only weakly
        // tied to length. A 400ms base sat inside that spread, so the deadline coin-flipped and threw
        // away the model's punctuation on ~30% of dictations to save 14-47ms.
        precondition(LLMCleaner.deadlineMs(words: 0) > 729)
        precondition(LLMCleaner.deadlineMs(words: 47) > 729)
        // ...and a long dictation still gets proportionally more, since cost does grow with length:
        // measured on qwen3-0.6b, 0.20s for twelve words against 1.51s for two hundred and forty.
        precondition(LLMCleaner.deadlineMs(words: 240) > 1510)
        precondition(LLMCleaner.deadlineMs(words: 100_000) == 2500)
        // Accurate resolves to a model several times the size, so it gets several times the budget at
        // every length: on the fast budget it is not more accurate, it just ships the same rule-cleaned
        // text later.
        for words in [0, 12, 240, 100_000] {
            precondition(LLMCleaner.deadlineMs(words: words, careful: true)
                            > LLMCleaner.deadlineMs(words: words) * 2)
        }

        // Theme migration: World was retired for Aurora, anything unknown lands on System.
        precondition(AppSettings.appearance(stored: nil) == .system)
        precondition(AppSettings.appearance(stored: "Retired") == .system)
        precondition(AppSettings.appearance(stored: "World") == .aurora)
        precondition(AppSettings.appearance(stored: "Dark") == .dark)
        // The joke theme still has to be legible, so it names a real face — a missing one makes
        // Font.custom fall back silently and the theme just looks like it forgot.
        precondition(Appearance.unhinged.palette.fontNames.contains { NSFont(name: $0, size: 12) != nil },
                     "no installed face among \(Appearance.unhinged.palette.fontNames)")

        let settings = AppSettings.shared
        let before = settings.dictionary
        settings.addDictionaryWords(["  worktree ", "Kubernetes", "worktree", ""])
        precondition(settings.dictionary.filter { $0 == "worktree" }.count == 1)
        precondition(settings.dictionary.contains("Kubernetes"))
        settings.dictionary = before

        // Recognizer bias comes from the words on screen, and a plain lowercase word in a code buffer
        // is the one a general model gets wrong ("query" heard as "quarry"). So plain domain words
        // survive, identifiers lead, and common English must not crowd them out of a capped list.
        let terms = AppContext(
            bundleID: "com.microsoft.vscode", appName: "Code", windowTitle: "db.ts",
            draft: "const rows = await db.query(sql) // just make sure the cache and the query are warm"
        ).draftTerms
        precondition(terms.contains("query") && terms.contains("cache"), "\(terms)")
        precondition(terms.contains(where: { $0.contains("db.query") }), "\(terms)")
        precondition(terms.firstIndex(where: { $0.contains("db.query") })! < terms.firstIndex(of: "query")!)
        precondition(!terms.contains("just") && !terms.contains("make") && !terms.contains("the"), "\(terms)")

        // A section left out of a sidebar group just disappears from the nav, silently.
        precondition(DashboardView.Section.groups.flatMap(\.items) == DashboardView.Section.allCases)

        checkAnchors()
        checkCorrections()
        checkVoiceCommands()
        checkFieldLabel()
        checkCaretJoin()
        checkHistoryRoundTrip()
        checkShortcuts()
        checkGestures()

        // The /no_think switch goes on its own LINE. Glued to "Transcript: <words>" it reads as part
        // of the transcript, and the low-touch rules promise every spoken word survives — so the
        // coding path copied it out, sometimes mangled past `sanitize` ("/no_thing", "/no_ideas") and
        // sometimes copying the nearest few-shot demo instead. 10 of 15 short terminal dictations
        // wrong glued, 0 of 15 on its own line.
        let switched = LLMCleaner.withThinkingOff(
            [["role": "user", "content": "App: Terminal (coding)\nTranscript: revert the last commit"]],
            model: "Qwen3-0.6B-MLX-4bit")
        let content = switched[0]["content"]!
        precondition(content.hasSuffix("\n/no_think"), "the switch must sit on its own line")
        precondition(content.contains("Transcript: revert the last commit\n"),
                     "the transcript line must survive the switch untouched")
        // Not a Qwen3 model, no switch: it would be a literal instruction to anything else.
        precondition(LLMCleaner.withThinkingOff(
            [["role": "user", "content": "hi"]], model: "llama-3.2-3b")[0]["content"] == "hi")
        checkCloudSync()
        checkAccurateResolution()
        checkVersionCompare()
        checkPillHitRegion()
        checkPillClickThrough()
        checkAnnotationFrames()
        checkParakeetStream()
        checkHeardAsEvidence()

        print("self-check passed")
    }

    // `ParakeetStream` resamples and runs the dictionary's CTC pass during speech, on copies of two
    // FluidAudio internals (the 15 s windows' 2 s overlap and how overlapping frames merge). Fed a
    // spoken clip in 100ms buffers, with a sample-rate change part way as a device switch gives, it
    // must reproduce exactly what FluidAudio computes from the whole clip on release — so a
    // FluidAudio bump that changes either internal fails here rather than shifting the dictionary.
    private static func checkParakeetStream() {
        // `load` would otherwise download ~700 MB, and offline it fails the check outright.
        let caches = [AsrModels.defaultCacheDirectory(for: .ultra), CtcModels.defaultCacheDirectory(for: .ctc110m)]
        guard caches.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            print("parakeet stream check skipped: models not on disk")
            return
        }
        let path = NSTemporaryDirectory() + "bisprblow-self-check.wav"
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-r", "130", "-o", path, "--file-format=WAVE", "--data-format=LEF32@48000", """
            We moved the auth tables to super base last week, and the preview builds now deploy on \
            versel. Ask clod to review the work tree before we merge, because the bisper blow \
            installer still bundles the parakeet weights. Kubernetes is not involved in any of \
            this. After that, the plan is to clean up the web hook handler, update the read me, \
            and cut a release once the cubernetes staging cluster is green again. Then we will ask \
            clawed to rewrite the super base migration and push it to versel before the demo on Friday.
            """]
        try! say.run()
        say.waitUntilExit()
        let file = try! AVAudioFile(forReading: URL(fileURLWithPath: path))
        let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try! file.read(into: whole)
        let samples = Array(UnsafeBufferPointer(start: whole.floatChannelData![0], count: Int(whole.frameLength)))
        let split = samples.count / 2
        precondition(Double(samples.count) / 48_000 > 30, "the clip must span three CTC windows")

        let vocabulary = ["Supabase", "Vercel", "Claude", "worktree", "BisprBlow", "Kubernetes", "webhook", "README"]
        let result = awaitSync { () -> (Bool, Bool, [String], [String]) in
            await Parakeet.shared.load()
            let ready = await Parakeet.shared.isReady
            precondition(ready, "Parakeet did not load")
            let stream = ParakeetStream()
            // The second half is labelled 44.1kHz: a device change, which must start a new converter.
            for (part, rate) in [(samples[..<split], 48_000.0), (samples[split...], 44_100.0)] {
                let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
                for start in stride(from: part.startIndex, to: part.endIndex, by: Int(rate) / 10) {
                    let piece = part[start..<min(start + Int(rate) / 10, part.endIndex)]
                    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(piece.count))!
                    buffer.frameLength = buffer.frameCapacity
                    piece.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: piece.count) }
                    stream.append(buffer)
                }
            }
            let (audio, ctc) = (await stream.finish())!
            let converter = AudioConverter()
            let expected = try! converter.resample(Array(samples[..<split]), from: 48_000)
                + converter.resample(Array(samples[split...]), from: 44_100)
            let check = try! await Parakeet.shared.checkIncremental(audio, ctc: ctc, vocabulary: vocabulary)
            precondition(ctc.count >= 2, "the whole windows must be done during speech, not on release")
            return (audio == expected, check.sameLogProbs, check.incremental, check.whole)
        }
        precondition(result.0, "streamed resample differs from AudioConverter.resample")
        precondition(result.1, "incremental CTC log-probs differ from spotKeywordsWithLogProbs")
        precondition(!result.3.isEmpty, "the clip must give the rescorer something to replace")
        precondition(result.2 == result.3, "incremental rescore \(result.2) differs from session.rescore \(result.3)")
    }

    // The Learn prompt for a heard-as is offered only when the audio fits the term within 1 per
    // token of the word the recognizer wrote. On the user's own clips (bench/asr, gitignored): a true
    // mishear must clear that bar, and a correct word changed to a term on purpose must not.
    private static func checkHeardAsEvidence() {
        let bench = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../bench/asr").standardized
        let caches = [AsrModels.defaultCacheDirectory(for: .ultra), CtcModels.defaultCacheDirectory(for: .ctc110m)]
        guard caches.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }),
              FileManager.default.fileExists(atPath: bench.appendingPathComponent("clips").path)
        else {
            print("heard-as evidence check skipped: models or bench/asr/clips not on disk")
            return
        }
        let vocabulary = try! String(contentsOf: bench.appendingPathComponent("vocab.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        // (clip, word Parakeet wrote, term the user typed over it, whether it was a mishear). The
        // mishears the audio cannot tell from a change of mind (Cloud, coin, CSH) are left out.
        let cases: [(String, String, String, Bool)] = [
            ("c04", "Christian", "Krishin", true), ("l02", "Christian", "Krishin", true),
            ("c05", "entry", "Sentry", true), ("c01", "works tree", "worktree", true),
            ("c09", "Docker file", "Dockerfile", true), ("c10", "11 labs", "ElevenLabs", true),
            ("c18", "model", "Modal", false), ("c02", "code", "Xcode", false),
            ("c05", "error", "Terraform", false), ("c17", "Write", "Vite", false),
            ("l03", "strip", "Stripe", false), ("c23", "thing", "staging", false),
            ("c07", "frontend", "Vercel", false), ("c18", "Apple", "Claude", false),
            ("c19", "shell", "zsh", false), ("c24", "invoice", "Stripe", false),
            ("c14", "config", "Terraform", false), ("c20", "doc", "Notion", false),
            ("c25", "team", "Northwind", false), ("c10", "voice", "Vapi", false),
            ("c11", "test", "Playwright", false), ("c07", "backend", "Modal", false),
            ("l01", "Mac", "MLX", false), ("c16", "invoices", "Metronome", false),
            ("c13", "this", "Vite", false), ("c22", "project", "Prisma", false),
        ]
        let results = awaitSync { () -> [(term: Float, heard: Float)?] in
            await Parakeet.shared.load()
            var out: [(term: Float, heard: Float)?] = []
            for (clip, heard, term, _) in cases {
                let file = try! AVAudioFile(forReading: bench.appendingPathComponent("clips/\(clip).wav"))
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
                try! file.read(into: buffer)
                precondition(file.processingFormat.sampleRate == 16_000, "bench clips are 16kHz")
                let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
                let result = await Parakeet.shared.transcribe(samples, vocabulary: vocabulary, heardAs: [:])
                out.append(await Parakeet.shared.scores(of: term, against: heard, in: result!.heard!))
            }
            return out
        }
        // Distance from the threshold, positive on the side each case belongs to. A change of mind
        // with no evidence gets no prompt, which is the side it belongs to.
        var closest = (mishear: Float.infinity, change: Float.infinity)
        for (c, score) in zip(cases, results) {
            let label = String(format: "heard-as %@ %@ → %@: term %.2f, heard %.2f",
                               c.0, c.1, c.2, score?.term ?? .nan, score?.heard ?? .nan)
            if c.3 {
                guard let score else { preconditionFailure("\(label): no evidence for a mishear") }
                precondition(Parakeet.supports(score), label)
                closest.mishear = min(closest.mishear, score.term + 1 - score.heard)
            } else if let score {
                precondition(!Parakeet.supports(score), label)
                closest.change = min(closest.change, score.heard - score.term - 1)
            }
        }
        print(String(format: "heard-as evidence: smallest margin %.2f over mishears, %.2f over changes of mind",
                     closest.mishear, closest.change))
    }

    // The pill opens on the sliver you can see, and nothing else. `onHover` ignores
    // `contentShape`, so for a while the shape below narrowed the drag and left the hover on the
    // full content box: measured on rightCentre, the pill sprang open with the pointer 23pt to the
    // left of anything drawn and anywhere down a 103pt strip where 42pt was visible.
    private static func checkPillHitRegion() {
        // Idle, side-anchored: a 42x9 sliver parked at the top of a 110x36 box.
        let box = CGRect(x: 0, y: 0, width: 110, height: 36)
        let region = PillHitRegion(size: CGSize(width: 42, height: 9), alignment: .top).path(in: box)
        precondition(region.contains(CGPoint(x: 55, y: 4)), "the middle of the sliver must open it")
        // The three directions the old bounds-based hover was wrong in, all invisible space.
        precondition(!region.contains(CGPoint(x: 55, y: 25)), "below the sliver must not")
        precondition(!region.contains(CGPoint(x: 10, y: 4)), "left of the sliver must not")
        precondition(!region.contains(CGPoint(x: 100, y: 4)), "right of the sliver must not")
        // Hovering grows it to the whole row, which is what lets the pointer reach the buttons.
        let open = PillHitRegion(size: CGSize(width: 110, height: 36), alignment: .top).path(in: box)
        precondition(open.contains(CGPoint(x: 55, y: 25)), "once open, the whole row holds it open")
    }

    // Every point of the panel the pill is not drawn on belongs to the app underneath. A borderless
    // panel takes all of them at the window-server level, so the pill lives in a window nine times
    // its own area and the difference has to be handed back by turning the whole panel
    // click-through. This checks the two halves of that: where the capsule sits on the panel, and
    // whether a screen point is on it.
    private static func checkPillClickThrough() {
        let box = CGSize(width: 110, height: 36)
        let sliver = PillHitRegion(size: CGSize(width: 42, height: 9), alignment: .bottom)
            .rect(in: CGRect(origin: .zero, size: box))
        // Parked at the bottom: the panel is the box plus a 6pt shadow margin, and the sliver sits
        // against the bottom of it.
        let flat = RecordingPillController.Anchor.bottomCentre.panelRect(sliver, box: box, margin: 6)
        precondition(flat == CGRect(x: 40, y: 33, width: 42, height: 9), "\(flat)")
        // Parked on the right: the pill turns 90°, so the same sliver is 9 wide and 42 tall, and it
        // hugs the right edge of a 48x122 panel rather than the bottom of a 122x48 one.
        let top = PillHitRegion(size: CGSize(width: 42, height: 9), alignment: .top)
            .rect(in: CGRect(origin: .zero, size: box))
        let right = RecordingPillController.Anchor.rightCentre.panelRect(top, box: box, margin: 6)
        precondition(right == CGRect(x: 33, y: 40, width: 9, height: 42), "\(right)")
        // …and the left edge is its mirror, 6pt in from the other side.
        let left = RecordingPillController.Anchor.leftCentre.panelRect(top, box: box, margin: 6)
        precondition(left == CGRect(x: 6, y: 40, width: 9, height: 42), "\(left)")

        // A panel parked bottom-centre, 122x48, with its bottom-left corner at (500, 100).
        let frame = CGRect(x: 500, y: 100, width: 122, height: 48)
        let capsule = RecordingPillController.capsule(flat, in: frame)
        // The sliver is the bottom 9pt of the panel, and screen y runs the other way.
        precondition(capsule.contains(CGPoint(x: 561, y: 110)), "the middle of the sliver is the pill")
        // The dead space this whole change exists to give back: above the sliver, and out to either
        // side of it, all of it inside the panel and none of it drawn.
        precondition(!capsule.contains(CGPoint(x: 561, y: 135)), "25pt above the sliver is not")
        precondition(!capsule.contains(CGPoint(x: 510, y: 110)), "left of the sliver is not")
        precondition(!capsule.contains(CGPoint(x: 615, y: 110)), "right of the sliver is not")
        // The rounded ends are not corners: the far corner of the sliver's own rect misses it.
        precondition(!capsule.contains(CGPoint(x: 540.2, y: 106.2)), "the capsule ends are round")
    }

    // The update banner appears only when this says so, and it is wrong in the direction that
    // matters: a string compare puts 0.10.0 below 0.9.0, so the first release past .9 would tell
    // nobody. A tag it cannot parse must never nag.
    private static func checkAnnotationFrames() {
        let t0 = Date()
        func f(_ s: Double, x: CGFloat = 0) -> Annotator.Frame {
            Annotator.Frame(t: t0.addingTimeInterval(s), jpeg: Data(), mouse: CGPoint(x: x, y: 0),
                            print: [UInt8](repeating: 0, count: 1024))
        }
        let frames = [f(-30), f(-5), f(2, x: 200), f(9, x: 400)]
        let got = Annotator.pick(frames, from: t0, to: t0.addingTimeInterval(4)).map { $0.t.timeIntervalSince(t0) }
        precondition(got == [-5, 2], "screen at the start, then what changed while speaking: \(got)")
        let many = (0..<10).map { f(Double($0)) }
        precondition(Annotator.pick(many, from: t0, to: t0.addingTimeInterval(10)).count == 4, "four screenshots at most")
        var clicked = (0..<10).map { f(Double($0)) }
        clicked[3].kind = .click
        clicked[7].kind = .hover
        let picked = Annotator.pick(clicked, from: t0, to: t0.addingTimeInterval(10)).map { $0.t.timeIntervalSince(t0) }
        precondition(picked.count == 4 && picked.contains(3) && picked.contains(7) && picked == picked.sorted(),
                     "clicks and hovers survive the cap, in time order: \(picked)")
        precondition(!Annotator.differs(f(0), f(1, x: 50)) && Annotator.differs(f(0), f(1, x: 200)),
                     "a nudge is the same frame, a move is a new one")
        let said = Annotator.sentences("This button should say save. Make the modal slide in smoother.")
        precondition(said.count == 2 && said[0].mid < 0.5 && said[1].mid > 0.5, "sentences placed by position: \(said)")
        precondition(Annotator.keywordMotion(said[1].text) && !Annotator.keywordMotion(said[0].text),
                     "motion words pick the filmstrip sentence")
        precondition(Annotator.keywordMotion("make this animation more flowy"))
    }

    private static func checkVersionCompare() {
        precondition(UpdateChecker.isNewer("v0.3.0", than: "0.2.0"))
        precondition(UpdateChecker.isNewer("v0.10.0", than: "0.9.0"))
        precondition(UpdateChecker.isNewer("v0.2.1", than: "0.2"))
        precondition(UpdateChecker.isNewer("v0.3.01", than: "0.3"))
        precondition(UpdateChecker.isNewer("v0.3.10", than: "0.3.09"))
        precondition(!UpdateChecker.isNewer("v0.2.0", than: "0.2.0"))
        precondition(!UpdateChecker.isNewer("v0.2.0", than: "0.2"))
        precondition(!UpdateChecker.isNewer("v0.1.9", than: "0.2.0"))
        precondition(!UpdateChecker.isNewer("nightly", than: "0.2.0"))
        precondition(!UpdateChecker.isNewer("v0.3.0", than: "dev"))
    }
}
