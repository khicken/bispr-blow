using System.Text.Json;

namespace BisprBlow;

// Text checks that need no model: sentence casing, the low-touch invariant, what the dictionary
// learns from a hand-typed fix, voice commands, the field's own name, history, and numbered lists.
static class SelfCheckText
{
    public static void Run()
    {
        LowercaseSentences();
        Styles();
        LowTouchInvariant();
        Corrections();
        VoiceCommands();
        FieldLabel();
        HistoryRoundTrip();
        NumberedList();
        DisfluencyRules();
        CheckDraft();
    }

    // The three kinds of word that must survive lowercasing sentence starts: the failure that matters
    // is a capital eaten off a term the user put in the dictionary to get it spelled that way.
    static void LowercaseSentences()
    {
        string[] vocab = ["Kubernetes", "Northwind", "Priya"];
        string Lower(string s) => LLMCleaner.LowercaseSentenceStarts(s, vocab);

        Check.Equal(Lower("Run the tests. Then commit."), "run the tests. then commit.");
        // "I" keeps its capital wherever it lands.
        Check.Equal(Lower("I think it works"), "I think it works");
        Check.Equal(Lower("I thought I did that."), "I thought I did that.");
        Check.Equal(Lower("I'm on it. I'll check."), "I'm on it. I'll check.");
        // Dictionary terms, acronyms, and internal capitals all keep theirs.
        Check.Equal(Lower("Kubernetes crashed again"), "Kubernetes crashed again");
        Check.Equal(Lower("Ship it. Kubernetes is fine."), "ship it. Kubernetes is fine.");
        Check.Equal(Lower("API returned a 500"), "API returned a 500");
        Check.Equal(Lower("GitHub is down"), "GitHub is down");
        Check.Equal(Lower("Priya said no"), "Priya said no");
        // Only sentence starts: a capital mid-sentence is the speaker's, not ours to take.
        Check.Equal(Lower("we told Alice and Bob"), "we told Alice and Bob");
        Check.Equal(Lower("Ask Sam about it"), "ask Sam about it");
        // A full stop inside quotes still ends the sentence; a comma does not start one.
        Check.Equal(Lower("He said \"go.\" Then he left."), "he said \"go.\" then he left.");
        Check.Equal(Lower("First, Then second"), "first, Then second");
        // Newlines open a sentence, and the text is otherwise returned byte for byte.
        Check.Equal(Lower("One thing\nTwo things"), "one thing\ntwo things");
        Check.Equal(Lower(""), "");
        Check.Equal(Lower("   Spaced   out  "), "   spaced   out  ");
    }

    // The three styles, the old switches' migration, and which context a window lands in.
    static void Styles()
    {
        string[] vocab = ["Kubernetes"];
        var text = "Thanks for the update. I'll ask Kubernetes about it.";
        Check.Equal(LLMCleaner.ApplyStyle(text, WritingStyle.Formal, vocab), text);
        Check.Equal(LLMCleaner.ApplyStyle("Ship it", WritingStyle.Formal, vocab), "Ship it.");
        Check.Equal(LLMCleaner.ApplyStyle("Did it work?", WritingStyle.Formal, vocab), "Did it work?");
        Check.Equal(LLMCleaner.ApplyStyle("One\nTwo", WritingStyle.Formal, vocab), "One\nTwo");
        Check.Equal(LLMCleaner.ApplyStyle("Ship it. I think Sam agrees.", WritingStyle.VeryCasual, vocab), "ship it. I think Sam agrees");
        Check.Equal(LLMCleaner.ApplyStyle("Kubernetes is down.", WritingStyle.VeryCasual, vocab), "Kubernetes is down");
        Check.Equal(LLMCleaner.ApplyStyle(text, WritingStyle.Casual, vocab), "Thanks for the update. I'll ask Kubernetes about it");
        Check.Equal(LLMCleaner.ApplyStyle(text, WritingStyle.VeryCasual, vocab), "thanks for the update. I'll ask Kubernetes about it");
        // A question mark is the speaker's, in every style.
        Check.Equal(LLMCleaner.ApplyStyle("Are you in?", WritingStyle.Casual, vocab), "Are you in?");

        Check.Equal(AppSettings.MigratedStyle(lowercase: true, period: true), WritingStyle.VeryCasual);
        Check.Equal(AppSettings.MigratedStyle(lowercase: true, period: false), WritingStyle.VeryCasual);
        Check.Equal(AppSettings.MigratedStyle(lowercase: false, period: true), WritingStyle.Formal);
        Check.Equal(AppSettings.MigratedStyle(lowercase: false, period: false), (WritingStyle?)null);

        Check.Equal(WritingStyle.Formal.Label(), "Formal.");
        Check.Equal(WritingStyle.Casual.Label(), "Casual");
        Check.Equal(WritingStyle.VeryCasual.Label(), "very casual");

        Check.Equal(new AppContext("slack", "Slack", "").Place, StyleContext.Messages);
        Check.Equal(new AppContext("OUTLOOK", "Outlook", "Inbox").Place, StyleContext.Email);
        Check.Equal(new AppContext("thunderbird", "Thunderbird", "").Place, StyleContext.Email);
        Check.Equal(new AppContext("chrome", "Chrome", "Inbox (3) - me@example.com - Gmail").Place, StyleContext.Email);
        Check.Equal(new AppContext("chrome", "Chrome", "Docs").Place, StyleContext.Other);
        Check.Equal(new AppContext("Code", "VS Code", "main.cs").Place, (StyleContext?)null);
        Check.Equal(new AppContext("WindowsTerminal", "Terminal", "").Place, (StyleContext?)null);
        Check.Equal(new AppContext("notepad", "Notepad", "").Place, (StyleContext?)StyleContext.Other);
    }

    // The coding path promises the model may only delete, repunctuate and respell; `RewordsContent`
    // makes that a fact. Every case here is one the few-shot demonstrates or the bench caught.
    static void LowTouchInvariant()
    {
        static bool Reworded(string cleaned, string raw, IReadOnlySet<string>? allowed = null) =>
            LLMCleaner.RewordsContent(cleaned, raw, allowed);

        // The low-touch few-shot outputs must all satisfy the invariant they teach.
        foreach (var (user, cleaned) in LLMCleaner.LowTouchFewShot)
        {
            var raw = user.Split('\n')[^1]["Transcript: ".Length..];
            Check.That(!Reworded(cleaned, raw), "few-shot violates the invariant: " + cleaned);
        }

        // Deleting fillers and rendering spoken symbols is what the path is for.
        Check.That(!Reworded("Run the tests with --verbose, and then commit.",
                             "run the the tests with um dash dash verbose and then uh commit"));
        Check.That(!Reworded("Check the .env file.", "check the dot env file"));
        // Numbers spoken as words, written as digits. "500s" keeps its plural.
        Check.That(!Reworded("Capping at 30 seconds, retry on 500s.",
                             "capping at thirty seconds retry on five hundreds"));
        // Two spoken words respelled as one compound.
        Check.That(!Reworded("A fixed backoff.", "a fixed back off"));
        // An identifier surviving verbatim is the whole point of the path.
        Check.That(!Reworded("The FLAG_RETRY_V2 flag is on for 10 percent of orgs.",
                             "the flag retry v2 flag is on for 10 percent of orgs"));

        // ...and the failures. A swapped word is the one LooksTruncated can never see: same length,
        // different meaning. Allowed only when the user handed us the term.
        Check.That(Reworded("Run it against the query.", "run it against the quarry"));
        Check.That(!Reworded("Run it against the query.", "run it against the quarry", new HashSet<string> { "query" }));
        Check.That(!Reworded("Push to prod.", "push to proud",
                             LLMCleaner.AllowedTerms([], ["prod", "db.query"])));
        // Reordering, which the prompt forbids and a length ratio cannot detect.
        Check.That(Reworded("Warm the index then cache the query.", "cache the query then warm the index"));
        // An invented connective: the model writing rather than cleaning.
        Check.That(Reworded("The spinner hangs. Furthermore, the session persists.",
                            "the spinner hangs the session persists"));
        // A compound may only be assembled from a pair at the scan head, never from two words at
        // opposite ends of the transcript.
        Check.That(Reworded("Backoff.", "back it off"));

        // And the reason this is gated on the coding path: a good polish-path rewrite fails it.
        Check.That(Reworded(
            "I tested the new build and the login flow is mostly working, but I found two issues. "
            + "First, the spinner never goes away. Second, when you log out it doesn't clear the session.",
            "okay so um i tested the new build and uh the login flow it's mostly working but i found "
            + "like two issues one is the spinner never goes away and two um when you log out it "
            + "doesn't clear the session"));
    }

    static bool SameWords(IEnumerable<string> actual, params string[] expected) => actual.SequenceEqual(expected);

    // Learning from a hand-typed fix, a new way to write to the dictionary, and the dictionary is the
    // one thing that can turn a correct transcript into a wrong one. Both halves are checked: what
    // counts as a correction, and what is worth keeping.
    static void Corrections()
    {
        static CorrectionWatcher.Correction? Fix(string before, string after) => CorrectionWatcher.Substitution(before, after);

        // One word swapped in place is the whole signal.
        var one = Fix("ask Devy about the deploy", "ask Devi about the deploy");
        Check.That(one?.Misheard == "Devy" && one?.Corrected == "Devi");

        // Punctuation belongs to the sentence, not to the word that goes in the dictionary.
        var punctuated = Fix("thanks, Devy.", "thanks, Devi.");
        Check.Equal(punctuated?.Corrected, "Devi");

        // Everything else is the user writing, and there is no telling which half of a rewrite was a
        // mishear. A second changed word, a word added, a word deleted: all null.
        Check.That(Fix("ask Devy about the deploy", "ask Devi about the release") == null);
        Check.That(Fix("ask Devy about it", "ask Devy about it today") == null);
        Check.That(Fix("ask Devy about it", "ask about it") == null);
        Check.That(Fix("same text", "same text") == null);

        // Worth keeping: a name the word list has never heard of, one edit away from what we wrote.
        Check.That(LLMCleaner.Learnable("Devy", "Devi"));
        Check.That(!LLMCleaner.Learnable("Bispr", "BisprBlow"));
        Check.That(LLMCleaner.Learnable("kubernetis", "Kubernetes"));

        // Not worth keeping: in all three the recognizer produced real English, so it got the word
        // right as far as the word list can tell. "code" to "Xcode" turned "just put a code fix for
        // it" into "just put a Xcode Vite for it", and it is indistinguishable from "prod" to "proud".
        Check.That(!LLMCleaner.Learnable("prod", "proud"));
        Check.That(!LLMCleaner.Learnable("code", "Xcode"));
        Check.That(!LLMCleaner.Learnable("shift", "Swift"));

        // Not a mishear at all: someone rewrote the word.
        Check.That(!LLMCleaner.Learnable("send", "cancel"));
        Check.That(!LLMCleaner.Learnable("Devi", "Devi"));

        // A word with a digit or an underscore is a variable name, not a dictated word.
        Check.That(!LLMCleaner.Learnable("userId", "user_id"));

        // Up to three words for up to three words, so a name split or joined is learned too.
        var joined = Fix("we use live kit here", "we use LiveKit here");
        Check.That(joined?.Misheard == "live kit" && joined?.Corrected == "LiveKit");
        Check.That(joined != null && SameWords(LLMCleaner.LearnedWords(joined), "LiveKit"));
        // A stretch that grew into other words is the user rewriting, and teaches nothing.
        var rewrite = Fix("send it to finance", "send it to the accountants");
        Check.That(rewrite != null && SameWords(LLMCleaner.LearnedWords(rewrite)));
        Check.That(Fix("meet me at noon", "meet you at dawn") == null);

        Check.That(SameWords(WisprImport.Corrections(
        [
            ("ask Devy about the deploy", "ask Devi about the deploy"),
            ("The plan is fine.", "the plan is fine"),
            ("ship it to prod", "ship it to proud"),
        ]), "Devi"));
        // A word that respells a dictation the user kept is not imported, nor one that only recases
        // it: "linear" in someone's maths is not the company.
        var harmless = LLMCleaner.Harmless(["Devi", "Kubernetes"], [], ["ask Devy about it", "Kubernetes is up"]);
        Check.That(SameWords(harmless, "Kubernetes"), string.Join(",", harmless));
        Check.That(LLMCleaner.Harmless(["Linear"], [], ["a linear fit"]).Count == 0);
    }

    // A voice command types only what follows the verb, and naming a field types nothing into it.
    static void VoiceCommands()
    {
        Check.Equal(VoiceCommand.TextToType("type looks good to me, ship it."), "looks good to me, ship it");
        Check.Equal(VoiceCommand.TextToType("Search Slack for metronome"), "metronome");
        Check.That(VoiceCommand.TextToType("click into the message box") == null);
        Check.That(VoiceCommand.TextToType("open the typescript file") == null);
    }

    // The field's own name is context too, and it leads: in an empty message box it is all there is.
    static void FieldLabel()
    {
        var terms = new AppContext("slack", "Slack", "Slack", "shipping this today", "Message #platform-team").DraftTerms;
        Check.That(terms.Contains("#platform-team"), string.Join(",", terms));
        Check.That(terms.Contains("shipping"), string.Join(",", terms));
    }

    // History is written and read by one JSON codec, and an empty history is indistinguishable from a
    // new install, so only a round trip catches a field the reader no longer understands.
    static void HistoryRoundTrip()
    {
        var entry = new DictationEntry(Guid.NewGuid(), new DateTime(2026, 9, 1, 12, 0, 0, DateTimeKind.Utc),
            "um so ship it", "Ship it.", "Claude", "Claude", "on-device", 1.5);
        var data = JsonSerializer.Serialize(new[] { entry }, HistoryStore.Json);
        var back = JsonSerializer.Deserialize<List<DictationEntry>>(data, HistoryStore.Json)!;
        Check.Equal(back.Count, 1);
        Check.Equal(back[0].Id, entry.Id);
        Check.Equal(back[0].Cleaned, entry.Cleaned);
        Check.Equal(back[0].Date, entry.Date);
        // The Mac reads the same file: camelCase keys, ISO-8601 date.
        Check.That(data.Contains("\"cleaned\":\"Ship it.\"") && data.Contains("2026-09-01T12:00:00Z"), data);
    }

    // Spoken enumerations become numbered lists. The first case is a real dictation, and so are most
    // of the false positives below.
    static void NumberedList()
    {
        static string List(string text) => LLMCleaner.NumberedList(text);

        Check.Equal(List("One is Agent Connection, two is Agent First Utterance, three is Agent "
                         + "Second Utterance, and four is Agent System."),
                    "1. Agent Connection\n2. Agent First Utterance\n3. Agent Second Utterance\n4. Agent System");
        Check.Equal(List("There are three things, one, I want to do this, two, I want to do that, "
                         + "and three, I want to also do that."),
                    "There are three things:\n1. I want to do this\n2. I want to do that\n3. I want to also do that");
        // The first number may sit mid-clause. This is the dictation that asked for the feature.
        Check.Equal(List("If you say something like one, I want this, two, I want that."),
                    "If you say something like:\n1. I want this\n2. I want that");
        Check.Equal(List("The first one is the Canary. So one, how do I test it? Two, what does the data look like?"),
                    "The first one is the Canary. So:\n1. How do I test it?\n2. What does the data look like?");
        // Ordinal words, a sentence per item, and prose after the last item. The polish few-shot turns
        // "one is ... two ..." into exactly this, so it is the shape the model path hands over.
        Check.Equal(List("I found two issues. First, the spinner never goes away. Second, logging out "
                         + "keeps the session. We should fix those before Friday."),
                    "I found two issues.\n1. The spinner never goes away.\n2. Logging out keeps the session.\n\nWe should fix those before Friday.");
        // Digits, the way a model writes them inline, and a full stop as the separator.
        Check.Equal(List("Plan: 1. fix the build. 2. ship it."), "Plan:\n1. Fix the build.\n2. Ship it.");
        Check.Equal(List("One. Fix the build. Two. Ship it."), "1. Fix the build.\n2. Ship it.");

        // Prose, all of it.
        string[] prose =
        [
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
        foreach (var text in prose) Check.That(List(text) == text, "became a list: " + text);
        // Already formatted, by the model or the speaker.
        Check.Equal(List("Steps:\n1. Build\n2. Ship"), "Steps:\n1. Build\n2. Ship");
    }

    // How many steps a cleanup takes with the transcript as its draft. One step per word means the
    // cursor lost its place and the draft does nothing.
    static void CheckDraft()
    {
        static int Steps(string transcript, string reply)
        {
            var ids = new List<string>();
            LLama.Native.LLamaToken Token(string word)
            {
                if (!ids.Contains(word)) ids.Add(word);
                return ids.IndexOf(word);
            }
            var cursor = new DraftCursor([.. transcript.Split(' ').Select(Token)], t => ids[(int)t]);
            var wanted = reply.Split(' ').Select(Token).ToArray();
            var steps = 0;
            for (var at = 0; at < wanted.Length; steps++)
            {
                cursor.Accept(wanted[at++]);
                var guess = cursor.Next();
                var right = 0;
                while (right < guess.Length && at < wanted.Length && guess[right].Equals(wanted[at]))
                {
                    cursor.Accept(wanted[at++]);
                    right++;
                }
                cursor.Checked(right == guess.Length);
            }
            return steps;
        }
        Check.Equal(Steps("a b c d e f g h", "a b c d e f g h"), 1);
        // A dropped filler, a new capital, and a comma the reply added or replaced.
        Check.Equal(Steps("a b um c d e f g", "a b c d e f g"), 2);
        Check.Equal(Steps("so a b c d e f", "A b c d e f"), 1);
        Check.Equal(Steps("a b c d e f", "a b , c d e f"), 2);
        Check.Equal(Steps("a b . c d e f", "a b , c d e f"), 2);
        // Repeated words are placed by the words before them.
        Check.Equal(Steps("the a b the c d um the e f g h", "the a b the c d the e f g h"), 2);
        // Nothing in common costs nothing extra.
        Check.Equal(Steps("a b c", "x y z"), 3);
    }

    // Filler "like", stutters and closed-class self-corrections that history.json showed surviving
    // (2026-12-10, memory/cleanup-quality.md), and the real uses of "like" that must not go.
    // Mirrors `checkDisfluencyRules` in SelfCheckText.swift.
    static void DisfluencyRules()
    {
        static string Rules(string s) => LLMCleaner.RuleClean(s, corrections: true);
        static string Post(string s) => LLMCleaner.StripFillers(s);
        static string Model(string s) => LLMCleaner.StripFillers(s, LLMCleaner.RepeatMode.Cautious);
        Check.Equal(Model("It was the the tests"), "It was the tests");
        Check.Equal(Model("I had had enough"), "I had had enough");
        Check.Equal(Model("She knew that that was true"), "She knew that that was true");
        Check.Equal(Model("It was really really slow"), "It was really really slow");
        Check.Equal(Model("Will will arrive Friday"), "Will will arrive Friday");
        Check.Equal(Model("No no no, stop"), "No no no, stop");
        Check.Equal(Model("It is what it is is fine"), "It is what it is is fine");
        Check.Equal(LLMCleaner.StripFillers("the the tests", LLMCleaner.RepeatMode.Off), "the the tests");
        Check.Equal(Rules("it costs thirty five, no, forty"), "It costs thirty five, no, forty");
        Check.Equal(Rules("it costs twenty-one, no, thirty"), "It costs twenty-one, no, thirty");
        Check.Equal(Post("sometimes they say like like, but why"), "sometimes they say like, but why");
        Check.Equal(Rules("I keep, like, like, messing it up."), "I keep messing it up.");
        Check.Equal(Post("an option to like um like add or remove"), "an option to like add or remove");
        Check.Equal(Post("like a simulation simulation view"), "like a simulation view");
        Check.Equal(Post("send me a link to that that spins it up"), "send me a link to that spins it up");
        Check.Equal(Rules("I, I think we should ship it"), "I think we should ship it");
        Check.Equal(Rules("the the tests pass"), "The tests pass");
        Check.Equal(Rules("Yep, yep."), "Yep, yep.");
        Check.Equal(Rules("Hello, hello."), "Hello, hello.");
        Check.Equal(Rules("It was really, really slow."), "It was really, really slow.");
        Check.Equal(Post("Like you're just putting random text here."), "You're just putting random text here.");
        Check.Equal(Post("We are spending. Like why can't we cut it?"), "We are spending. Why can't we cut it?");
        Check.Equal(Post("It looks bad. Like make it read more natural."), "It looks bad. Make it read more natural.");
        Check.Equal(Post("and like we're not done"), "and we're not done");
        Check.Equal(Post("so the agents can like easily use that"), "so the agents can easily use that");
        Check.Equal(Post("it is like really slow"), "it is really slow");
        Check.Equal(Post("you are gonna like actually provide data"), "you are gonna actually provide data");
        string[] keep =
        [
            "I like it.", "It looks like rain.", "Do it like this.", "Like this customer issue.",
            "Like I said, it works.", "Like we did last time.", "I would like to go.",
            "It sounds like really bad news.", "I used to like really spicy food.",
            "You can like really obscure bands.", "People like you.", "Something like that.",
            "Feels like a bug.", "Try it and like it.", "Like what?",
        ];
        foreach (var text in keep) Check.That(Rules(text) == text, "real like eaten: " + text);
        Check.Equal(Rules("send it Tuesday, no, Wednesday"), "Send it Wednesday");
        Check.Equal(Rules("meet at 2 actually 3"), "Meet at 3");
        Check.Equal(Rules("we need two, no, three, sorry, four servers"), "We need four servers");
        Check.Equal(LLMCleaner.RuleClean("send it Tuesday, no, Wednesday"), "Send it Tuesday, no, Wednesday");
        Check.Equal(Rules("There's one, no one else."), "There's one, no one else.");
        Check.Equal(Rules("Is it Tuesday? No, Wednesday."), "Is it Tuesday? No, Wednesday.");
        Check.Equal(Rules("Friday, no meetings."), "Friday, no meetings.");
        Check.Equal(Rules("We could do Redis, or actually Postgres."), "We could do Redis, or actually Postgres.");
    }
}
