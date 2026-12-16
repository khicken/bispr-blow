import Foundation

extension SelfCheck {
    // Lowercase sentence starts, and the three kinds of word that must survive it: the failure that
    // matters is a capital eaten off a term the user put in the dictionary to get it spelled that way.
    static func checkLowercaseSentences() {
        let vocab = ["Kubernetes", "Northwind", "Priya"]
        func lower(_ s: String) -> String { LLMCleaner.lowercaseSentenceStarts(s, keeping: vocab) }

        precondition(lower("Run the tests. Then commit.") == "run the tests. then commit.")
        // "I" keeps its capital wherever it lands. This case used to assert the opposite, which is
        // how "i thought I did that" reached a real dictation looking like a typo.
        precondition(lower("I think it works") == "I think it works")
        precondition(lower("I thought I did that.") == "I thought I did that.")
        precondition(lower("I'm on it. I'll check.") == "I'm on it. I'll check.")
        // Dictionary terms, acronyms, and internal capitals all keep theirs.
        precondition(lower("Kubernetes crashed again") == "Kubernetes crashed again")
        precondition(lower("Ship it. Kubernetes is fine.") == "ship it. Kubernetes is fine.")
        precondition(lower("API returned a 500") == "API returned a 500")
        precondition(lower("GitHub is down") == "GitHub is down")
        precondition(lower("Priya said no") == "Priya said no")
        // Only sentence starts: a capital mid-sentence is the speaker's, not ours to take.
        precondition(lower("we told Alice and Bob") == "we told Alice and Bob")
        precondition(lower("Ask Sam about it") == "ask Sam about it")
        // A full stop inside quotes still ends the sentence; a comma does not start one.
        precondition(lower("He said \"go.\" Then he left.") == "he said \"go.\" then he left.")
        precondition(lower("First, Then second") == "first, Then second")
        // Newlines open a sentence, and the text is otherwise returned byte for byte.
        precondition(lower("One thing\nTwo things") == "one thing\ntwo things")
        precondition(lower("") == "")
        precondition(lower("   Spaced   out  ") == "   spaced   out  ")
    }

    // The three styles, which context picks one, and the move off the two old switches.
    static func checkWritingStyles() {
        let text = "I can send it. Then Sam replies."
        precondition(WritingStyle.formal.apply(text, vocabulary: []) == "I can send it. Then Sam replies.")
        precondition(WritingStyle.formal.apply("Ship it", vocabulary: []) == "Ship it.")
        precondition(WritingStyle.formal.apply("Did it work?", vocabulary: []) == "Did it work?")
        precondition(WritingStyle.casual.apply(text, vocabulary: []) == "I can send it. Then Sam replies")
        precondition(WritingStyle.veryCasual.apply("Ship it. I think Sam agrees.", vocabulary: [])
                     == "ship it. I think Sam agrees")
        precondition(WritingStyle.veryCasual.apply("Kubernetes is down.", vocabulary: ["Kubernetes"])
                     == "Kubernetes is down")
        // The preview is the post-pass itself.
        precondition(WritingStyle.formal.sample.hasSuffix(".") && WritingStyle.formal.sample.first == "H")
        precondition(!WritingStyle.casual.sample.hasSuffix(".") && WritingStyle.casual.sample.first == "H")
        precondition(!WritingStyle.veryCasual.sample.hasSuffix(".") && WritingStyle.veryCasual.sample.first == "h")

        func context(_ id: String, _ title: String = "") -> StyleContext? {
            StyleContext(AppContext(bundleID: id, appName: "", windowTitle: title))
        }
        precondition(context("com.tinyspeck.slackmacgap") == .messages)
        precondition(context("com.apple.mail") == .email)
        precondition(context("com.superhuman.electron") == .email)
        precondition(context("com.google.Chrome", "Inbox - Gmail") == .email)
        precondition(context("com.google.Chrome", "Docs") == .other)
        precondition(context("com.apple.Notes") == .other)
        precondition(context("com.apple.Terminal") == nil)

        func migrated(_ values: [String: Bool]) -> [StyleContext: WritingStyle] {
            let suite = "bisprblow.selfcheck.styles"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            defer { defaults.removePersistentDomain(forName: suite) }
            for (key, value) in values { defaults.set(value, forKey: key) }
            let styles = WritingStyle.load(from: defaults)
            precondition(defaults.object(forKey: "lowercaseSentences") == nil, "old key left behind")
            precondition(WritingStyle.load(from: defaults) == styles, "migration is not stable")
            return styles
        }
        func all(_ style: WritingStyle) -> [StyleContext: WritingStyle] {
            Dictionary(uniqueKeysWithValues: StyleContext.allCases.map { ($0, style) })
        }
        precondition(migrated(["lowercaseSentences": true, "endWithPeriod": true]) == all(.veryCasual))
        precondition(migrated(["endWithPeriod": true]) == all(.formal))
        precondition(migrated(["lowercaseSentences": true]) == all(.veryCasual))
        let defaults: [StyleContext: WritingStyle] = [.messages: .casual, .email: .formal, .other: .formal]
        precondition(migrated(["lowercaseSentences": false]) == defaults)
        precondition(migrated(["lowercaseSentences": false, "endWithPeriod": false]) == defaults)
        precondition(migrated([:]) == [.messages: .casual, .email: .formal, .other: .formal])
    }

    // The coding path promises the model may only delete, repunctuate and respell; `rewordsContent`
    // makes that a fact. Every case here is one the few-shot demonstrates or the bench caught.
    static func checkLowTouchInvariant() {
        let reworded = LLMCleaner.rewordsContent

        // The three low-touch few-shot outputs must all satisfy the invariant they teach.
        for (user, cleaned) in LLMCleaner.lowTouchFewShot {
            let raw = String(user.split(separator: "\n").last!.dropFirst("Transcript: ".count))
            precondition(!reworded(cleaned, raw, []), "few-shot violates the invariant: \(cleaned)")
        }

        // Deleting fillers and rendering spoken symbols is what the path is for.
        precondition(!reworded("Run the tests with --verbose, and then commit.",
                               "run the the tests with um dash dash verbose and then uh commit", []))
        precondition(!reworded("Check the .env file.", "check the dot env file", []))
        // Numbers spoken as words, written as digits. "500s" keeps its plural.
        precondition(!reworded("Capping at 30 seconds, retry on 500s.",
                               "capping at thirty seconds retry on five hundreds", []))
        // Two spoken words respelled as one compound.
        precondition(!reworded("A fixed backoff.", "a fixed back off", []))
        // An identifier surviving verbatim is the whole point of the path.
        precondition(!reworded("The FLAG_RETRY_V2 flag is on for 10 percent of orgs.",
                               "the flag retry v2 flag is on for 10 percent of orgs", []))

        // ...and the failures. A swapped word is the one looksTruncated can never see: same length,
        // different meaning. Allowed only when the user handed us the term.
        precondition(reworded("Run it against the query.", "run it against the quarry", []))
        precondition(!reworded("Run it against the query.", "run it against the quarry", ["query"]))
        precondition(!reworded("Push to prod.", "push to proud",
                               LLMCleaner.allowedTerms(vocabulary: [], draftTerms: ["prod", "db.query"])))
        // Reordering, which the prompt forbids and a length ratio cannot detect.
        precondition(reworded("Warm the index then cache the query.",
                              "cache the query then warm the index", []))
        // An invented connective — the model writing rather than cleaning.
        precondition(reworded("The spinner hangs. Furthermore, the session persists.",
                              "the spinner hangs the session persists", []))
        // A compound may only be assembled from a pair at the scan head, never from two words at
        // opposite ends of the transcript.
        precondition(reworded("Backoff.", "back it off", []))

        // And the reason this is gated on the coding path: a good polish-path rewrite fails it.
        precondition(reworded(
            "I tested the new build and the login flow is mostly working, but I found two issues. "
            + "First, the spinner never goes away. Second, when you log out it doesn't clear the session.",
            "okay so um i tested the new build and uh the login flow it's mostly working but i found "
            + "like two issues one is the spinner never goes away and two um when you log out it "
            + "doesn't clear the session", []))
    }

    // Learning from a hand-typed fix, a new way to write to the dictionary — and the dictionary is
    // the one thing that can turn a correct transcript into a wrong one. Both halves are checked:
    // what counts as a correction, and what is worth keeping.
    static func checkCorrections() {
        func fix(_ before: String, _ after: String) -> CorrectionWatcher.Correction? {
            CorrectionWatcher.substitution(from: before, to: after)
        }

        // One word swapped in place is the whole signal.
        let one = fix("ask Devy about the deploy", "ask Devi about the deploy")
        precondition(one?.misheard == "Devy" && one?.corrected == "Devi")

        // Punctuation belongs to the sentence, not to the word that goes in the dictionary.
        let punctuated = fix("thanks, Devy.", "thanks, Devi.")
        precondition(punctuated?.corrected == "Devi", "\(punctuated?.corrected ?? "nil")")

        // Everything else is the user writing, and there is no telling which half of a rewrite was a
        // mishear. A second changed word, a word added, a word deleted: all nil.
        precondition(fix("ask Devy about the deploy", "ask Devi about the release") == nil)
        precondition(fix("ask Devy about it", "ask Devy about it today") == nil)
        precondition(fix("ask Devy about it", "ask about it") == nil)
        precondition(fix("same text", "same text") == nil)

        // Worth keeping: a name the word list has never heard of, one edit away from what we wrote.
        precondition(LLMCleaner.learnable(misheard: "Devy", corrected: "Devi"))
        precondition(LLMCleaner.learnable(misheard: "Bispr", corrected: "BisprBlow") == false)
        precondition(LLMCleaner.learnable(misheard: "kubernetis", corrected: "Kubernetes"))

        // Not worth keeping: in all three the recognizer produced real English, so it got the word
        // right as far as the word list can tell. "code" → "Xcode" is the pair that turned "just put
        // a code fix for it" into "just put a Xcode Vite for it", and it is indistinguishable from
        // "prod" → "proud".
        precondition(LLMCleaner.learnable(misheard: "prod", corrected: "proud") == false)
        precondition(LLMCleaner.learnable(misheard: "code", corrected: "Xcode") == false)
        precondition(LLMCleaner.learnable(misheard: "shift", corrected: "Swift") == false)

        // Not a mishear at all: someone rewrote the word.
        precondition(LLMCleaner.learnable(misheard: "send", corrected: "cancel") == false)
        precondition(LLMCleaner.learnable(misheard: "Devi", corrected: "Devi") == false)

        // A word with a digit or an underscore is a variable name, not a dictated word.
        precondition(LLMCleaner.learnable(misheard: "userId", corrected: "user_id") == false)

        // Up to three words for up to three words, so a name split or joined is learned too.
        let joined = fix("we use live kit here", "we use LiveKit here")
        precondition(joined?.misheard == "live kit" && joined?.corrected == "LiveKit")
        precondition(joined.map(LLMCleaner.learnedWords(from:)) == ["LiveKit"])
        // Short real words in the fix are not new words.
        let shortWords = fix("we usually in physical CLI", "we use the Infisical CLI")
        precondition(shortWords?.misheard == "usually in physical" && shortWords?.corrected == "use the Infisical")
        precondition(shortWords.map(LLMCleaner.learnedWords(from:)) == ["Infisical"])
        // web2 lists "manage" but not "managing": the inflection still counts as English, so the
        // recognizer's dictionary pass may not turn it into "staging".
        precondition(LLMCleaner.isEnglishWord("managing") && LLMCleaner.isEnglishWord("running"))
        precondition(!LLMCleaner.isEnglishWord("infisical") && !LLMCleaner.isEnglishWord("devy"))
        precondition(!Parakeet.isMishear("managing", of: "staging"))
        // A stretch that grew into other words is the user rewriting, and teaches nothing.
        let rewrite = fix("send it to finance", "send it to the accountants")
        precondition(rewrite.map(LLMCleaner.learnedWords(from:)) == [])
        precondition(fix("meet me at noon", "meet you at dawn") == nil)

        precondition(WisprImport.corrections(in: [
            ("ask Devy about the deploy", "ask Devi about the deploy"),
            ("The plan is fine.", "the plan is fine"),
            ("ship it to prod", "ship it to proud"),
        ]) == ["Devi"])
        // A word that respells a dictation the user kept is not imported, nor one that only recases
        // it: "linear" in someone's maths is not the company.
        let harmless = LLMCleaner.harmless(["Devi", "Kubernetes"], vocabulary: [],
                                            dictations: ["ask Devy about it", "Kubernetes is up"])
        precondition(harmless == ["Kubernetes"], "\(harmless)")
        precondition(LLMCleaner.harmless(["Linear"], vocabulary: [], dictations: ["a linear fit"]).isEmpty)
    }

    // A voice command types only what follows the verb, and naming a field types nothing into it.
    static func checkVoiceCommands() {
        precondition(VoiceCommand.textToType(in: "type looks good to me, ship it.") == "looks good to me, ship it")
        precondition(VoiceCommand.textToType(in: "Search Slack for metronome") == "metronome")
        precondition(VoiceCommand.textToType(in: "click into the message box") == nil)
        precondition(VoiceCommand.textToType(in: "open the typescript file") == nil)
    }

    // The field's own name is context too, and it leads: in an empty message box it is all there is.
    static func checkFieldLabel() {
        let terms = AppContext(
            bundleID: "com.tinyspeck.slackmacgap", appName: "Slack",
            windowTitle: "Slack", draft: "shipping this today",
            fieldLabel: "Message #platform-team"
        ).draftTerms
        precondition(terms.contains("#platform-team"), "\(terms)")
        precondition(terms.contains("shipping"), "\(terms)")
    }

    // History is written and read by two separate JSON codecs, and they once disagreed about dates —
    // so every launch decoded nothing, `try?` swallowed it, and history silently started over. An
    // empty history is indistinguishable from a new install, so only a round trip catches this.
    static func checkHistoryRoundTrip() {
        let entry = DictationEntry(
            id: UUID(), date: Date(timeIntervalSince1970: 1_788_000_000),
            raw: "um so ship it", cleaned: "Ship it.", appName: "Claude",
            bundleID: "com.anthropic.claudefordesktop", provider: "on-device",
            durationSeconds: 1.5)
        let data = try! HistoryStore.encoder.encode([entry])
        let back = try! HistoryStore.decoder.decode([DictationEntry].self, from: data)
        precondition(back.count == 1)
        precondition(back[0].id == entry.id)
        precondition(back[0].cleaned == entry.cleaned)
        precondition(Int(back[0].date.timeIntervalSince1970) == 1_788_000_000,
                     "history date did not survive the round trip: \(back[0].date)")
    }

    // Spoken enumerations become numbered lists. The first case is a real dictation (Wispr
    // Flow's history on this machine), and so are most of the false positives below.
    static func checkBullets() {
        let b = LLMCleaner.bulleted
        let points = "We should not do multi-select at all. We've already removed that, which is good. "
            + "Also, the version history is messed up, so we need to fix that. Basically it should just have the version "
            + "name with the current one as a little subtitle on it. Next, we should update bulk edit as well and make "
            + "it faster for everyone. And another thing, the default persona name should be updated to a name that does not sound like "
            + "a person's name. Finally, org switch I already fixed that in a separate chat earlier today with the team."
        let out = b(points).components(separatedBy: "\n")
        precondition(out.count == 6 && out.allSatisfy { $0.hasPrefix("- ") }, "one bullet per point: \(out)")
        precondition(out[2].contains("Basically") && out[4].hasPrefix("- And another"), "carry-ons join, a new \"and\" point does not: \(out)")
        precondition(b("Short one. Two. Three.") == "Short one. Two. Three.", "short dictations stay prose")
        // The same points with no listing words, and two real dictations of questions that the
        // length-only rule bulleted. All stay prose.
        let unmarked = points.replacingOccurrences(of: "Also, ", with: "").replacingOccurrences(of: "Next, ", with: "")
            .replacingOccurrences(of: "Finally, ", with: "")
        for prose in [unmarked,
                      "I thought we were fully off the follow-up SMS feature. We were supposed to fully deprecate that. "
                        + "We had a completed ticket on it. What happened? Because Mia, one of our customers, created a "
                        + "simulation in the last week using follow-up SMS when it's not supposed to even be offered in a "
                        + "product anymore. This was these customer journeys. So what happened? Do we not fully remove? "
                        + "What happened? Are there other customers that continue to use follow-up SMS? Can you check that?",
                      "Are our checks robust enough? Do we think we looked at a sample of 20 and looked at our memory to "
                        + "see in the past three weeks when we were going in 10 different circles to check our data, "
                        + "regenerate the data, run the training, and then the training didn't work because the data sucked "
                        + "and then we looped that about 10 more times. Do we avoid any of those previously encountered "
                        + "issues? You're gonna evaluate on a small sample first and then make sure that our checks are good "
                        + "for that case. And if that's fine, then we can start training."] {
            precondition(b(prose) == prose, "no listing words, no bullets: \(b(prose))")
        }

        let marks = LLMCleaner.bulletMarks
        precondition(marks("For the offsite:\n- Book the venue.\n* Order lunch.") == "For the offsite:\n• Book the venue.\n• Order lunch.")
        precondition(marks("Use --force - carefully.\n-1 is the default.") == "Use --force - carefully.\n-1 is the default.", "only a line-start mark")
        let model = "For the offsite:\n- We need to book the venue by Friday.\n- Someone has to order lunch."
        precondition(LLMCleaner.numberedList(model) == model, "a model list is not renumbered")
        precondition(LLMCleaner.lowercaseSentenceStarts("Plan:\n• Book it.\n• Order lunch.", keeping: [])
                     == "plan:\n• book it.\n• order lunch.", "a bullet item starts a sentence")
    }

    static func checkSpokenQuotes() {
        let q = LLMCleaner.spokenQuotes
        precondition(q("He said quote ship it unquote and left.") == "He said \"ship it\" and left.")
        precondition(q("The button says, quote, Try again. End quote.") == "The button says, \"Try again\".")
        precondition(q("Open quote hello close quote, she wrote.") == "\"hello\", she wrote.")
        // No closing word, so nothing says where it ends.
        precondition(q("I got a quote for the roof.") == "I got a quote for the roof.")
        precondition(q("I got a quote for the roof and he said quote too high unquote.")
                     == "I got a quote for the roof and he said \"too high\".")
        precondition(q("He's a quote unquote expert and she said quote no unquote.")
                     == "He's a quote unquote expert and she said \"no\".")
        precondition(LLMCleaner.sanitize("\"Connection refused\" is what it says, then \"Try again\"", fallback: "")
                     == "\"Connection refused\" is what it says, then \"Try again\"", "keep quotes that belong to the text")
        precondition(LLMCleaner.sanitize("\"Ship it today.\"", fallback: "") == "Ship it today.", "strip a wrapper")
    }

    static func checkSpokenPunctuation() {
        let p = LLMCleaner.spokenPunctuation
        precondition(p("Status exclamation point.") == "Status!")
        precondition(p("Is it done question mark") == "Is it done?")
        precondition(p("Wait, exclamation mark, really question mark.") == "Wait! really?")
        precondition(p("Can you do question marks and exclamation points") == "Can you do question marks and exclamation points")
    }

    static func checkNumberedList() {
        let list = LLMCleaner.numberedList

        precondition(list("One is Agent Connection, two is Agent First Utterance, three is Agent "
                          + "Second Utterance, and four is Agent System.")
                     == "1. Agent Connection\n2. Agent First Utterance\n3. Agent Second Utterance\n4. Agent System")
        precondition(list("There are three things, one, I want to do this, two, I want to do that, "
                          + "and three, I want to also do that.")
                     == "There are three things:\n1. I want to do this\n2. I want to do that\n3. I want to also do that")
        // The first number may sit mid-clause. This is the dictation that asked for the feature.
        precondition(list("If you say something like one, I want this, two, I want that.")
                     == "If you say something like:\n1. I want this\n2. I want that")
        precondition(list("The first one is the Canary. So one, how do I test it? Two, what does the data look like?")
                     == "The first one is the Canary. So:\n1. How do I test it?\n2. What does the data look like?")
        // Ordinal words, a sentence per item, and prose after the last item. The polish few-shot turns
        // "one is ... two ..." into exactly this, so it is the shape the model path hands over.
        precondition(list("I found two issues. First, the spinner never goes away. Second, logging out "
                          + "keeps the session. We should fix those before Friday.")
                     == "I found two issues.\n1. The spinner never goes away.\n2. Logging out keeps the session.\n\nWe should fix those before Friday.")
        // Digits, the way a model writes them inline, and a full stop as the separator.
        precondition(list("Plan: 1. fix the build. 2. ship it.") == "Plan:\n1. Fix the build.\n2. Ship it.")
        precondition(list("One. Fix the build. Two. Ship it.") == "1. Fix the build.\n2. Ship it.")

        // Prose, all of it.
        for prose in ["I have two questions about the deploy.",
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
                      "Upgrade to Gemini 2.5 Flash. 2.5 Flash is deprecated."] {
            precondition(list(prose) == prose, "became a list: \(prose)")
        }
        // Already formatted, by the model or the speaker.
        precondition(list("Steps:\n1. Build\n2. Ship") == "Steps:\n1. Build\n2. Ship")
    }

    // Filler "like", stutters and closed-class self-corrections that history.json showed surviving
    // (2026-12-10, memory/cleanup-quality.md), and the real uses of "like" that must not go.
    static func checkDisfluencyRules() {
        func rules(_ s: String) -> String { LLMCleaner.ruleClean(s, corrections: true) }
        func post(_ s: String) -> String { LLMCleaner.stripFillers(s) }
        // Shipped from the model path: "they say like like, but".
        precondition(post("sometimes they say like like, but why") == "sometimes they say like, but why")
        precondition(rules("I keep, like, like, messing it up.") == "I keep messing it up.")
        precondition(post("an option to like um like add or remove") == "an option to like add or remove")
        // Stutters survive the model; collapse them after it too.
        precondition(post("like a simulation simulation view") == "like a simulation view")
        precondition(post("send me a link to that that spins it up") == "send me a link to that spins it up")
        precondition(rules("I, I think we should ship it") == "I think we should ship it")
        precondition(rules("the the tests pass") == "The tests pass")
        // On the model path only same-case repeats of words never doubled on purpose go; the coding
        // path takes none out.
        func model(_ s: String) -> String { LLMCleaner.stripFillers(s, repeats: .cautious) }
        precondition(model("It was the the tests") == "It was the tests")
        precondition(model("I had had enough") == "I had had enough")
        precondition(model("She knew that that was true") == "She knew that that was true")
        precondition(model("It was really really slow") == "It was really really slow")
        precondition(model("Will will arrive Friday") == "Will will arrive Friday")
        precondition(model("No no no, stop") == "No no no, stop")
        precondition(model("It is what it is is fine") == "It is what it is is fine")
        precondition(LLMCleaner.stripFillers("the the tests", repeats: .off) == "the the tests")
        // A number word before the first number makes it half of a number, not a slot.
        precondition(rules("it costs thirty five, no, forty") == "It costs thirty five, no, forty")
        precondition(rules("it costs twenty-one, no, thirty") == "It costs twenty-one, no, thirty")
        // Deliberate repeats stay.
        precondition(rules("Yep, yep.") == "Yep, yep.")
        precondition(rules("Hello, hello.") == "Hello, hello.")
        precondition(rules("It was really, really slow.") == "It was really, really slow.")
        // Sentence-initial restart "like".
        precondition(post("Like you're just putting random text here.") == "You're just putting random text here.")
        precondition(post("We are spending. Like why can't we cut it?") == "We are spending. Why can't we cut it?")
        precondition(post("It looks bad. Like make it read more natural.") == "It looks bad. Make it read more natural.")
        precondition(post("and like we're not done") == "and we're not done")
        // Approximating adverbs after a word that cannot make "like" the verb.
        precondition(post("so the agents can like easily use that") == "so the agents can easily use that")
        precondition(post("it is like really slow") == "it is really slow")
        precondition(post("you are gonna like actually provide data") == "you are gonna actually provide data")
        // Real "like" — verb, comparison, "as" — is never touched.
        for keep in ["I like it.", "It looks like rain.", "Do it like this.", "Like this customer issue.",
                     "Like I said, it works.", "Like we did last time.", "I would like to go.",
                     "It sounds like really bad news.", "I used to like really spicy food.",
                     "You can like really obscure bands.", "People like you.", "Something like that.",
                     "Feels like a bug.", "Try it and like it.", "Like what?"] {
            precondition(rules(keep) == keep, "real like eaten: \(keep)")
        }
        // Closed-class self-corrections, only when asked (never on the coding path).
        precondition(rules("send it Tuesday, no, Wednesday") == "Send it Wednesday")
        precondition(rules("meet at 2 actually 3") == "Meet at 3")
        precondition(rules("we need two, no, three, sorry, four servers") == "We need four servers")
        precondition(LLMCleaner.ruleClean("send it Tuesday, no, Wednesday") == "Send it Tuesday, no, Wednesday")
        precondition(rules("There's one, no one else.") == "There's one, no one else.")
        precondition(rules("Is it Tuesday? No, Wednesday.") == "Is it Tuesday? No, Wednesday.")
        precondition(rules("Friday, no meetings.") == "Friday, no meetings.")
        precondition(rules("We could do Redis, or actually Postgres.") == "We could do Redis, or actually Postgres.")
    }
}
